import AppKit
import GhosttyTerminal
import QuartzCore
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case general
    case projects
    case repository
    case autonomy
    case providers
    case skills
    case engines
    case simulators
    case terminal
    case app

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return String(localized: "General")
        case .projects: return String(localized: "Projects")
        case .repository: return String(localized: "Repository")
        case .autonomy: return String(localized: "Autonomy")
        case .providers: return String(localized: "API Providers")
        case .skills: return String(localized: "Skills")
        case .engines: return String(localized: "Engines")
        case .simulators: return String(localized: "Simulators & Build")
        case .terminal: return String(localized: "Terminal Appearance")
        case .app: return String(localized: "App")
        }
    }

    var summary: String {
        switch self {
        case .general: return String(localized: "Server status, sync cadence, agent memory, language and notifications.")
        case .projects: return String(localized: "Projects group the repositories K9 watches and share one document with their agents.")
        case .repository: return String(localized: "The GitHub repository K9 watches, the local clone and your own PRs.")
        case .autonomy: return String(localized: "How far K9 can move forward on its own without your confirmation.")
        case .providers: return String(localized: "Model providers used for triage, summaries, agent memory and the K9 Agent.")
        case .skills: return String(localized: "Skills you installed for your coding agents, for the K9 Agent to use.")
        case .engines: return String(localized: "Command-line agents that write the code in Rex tabs.")
        case .simulators: return String(localized: "Simulators assigned to tasks, and the shared build cache.")
        case .terminal: return String(localized: "How terminals in Live Rex look. Saved on this Mac, not in config.toml.")
        case .app: return String(localized: "Nothing here is written to config.toml.")
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .projects: return "square.stack.3d.up"
        case .repository: return "shippingbox"
        case .autonomy: return "slider.horizontal.3"
        case .providers: return "cpu"
        case .skills: return "puzzlepiece.extension"
        case .engines: return "engine.combustion"
        case .simulators: return "iphone"
        case .terminal: return "paintbrush"
        case .app: return "macwindow"
        }
    }
}

enum SettingsCardKind: String, CaseIterable, Hashable {
    case server
    case sync
    case scheduling
    case memory
    case agentShell
    case language
    case projects
    case location
    case myPRs
    case level
    case advance
    case gates
    case verification
    case afterMerge
    case subscriptions
    case providers
    case providerUsage
    case providerFallback
    case skills
    case engines
    case engineFallback
    case simulatorPool
    case buildCache
    case terminalFont
    case terminalCursor
    case terminalColors
    case terminalPadding
    case updates
    case commandLineTool
    case dataLocation
    case acknowledgements

    var section: SettingsSection {
        switch self {
        case .server, .sync, .scheduling, .memory, .agentShell, .language: return .general
        case .projects: return .projects
        case .location, .myPRs: return .repository
        case .level, .advance, .gates, .verification, .afterMerge: return .autonomy
        case .subscriptions, .providers, .providerUsage, .providerFallback: return .providers
        case .skills: return .skills
        case .engines, .engineFallback: return .engines
        case .simulatorPool, .buildCache: return .simulators
        case .terminalFont, .terminalCursor, .terminalColors, .terminalPadding: return .terminal
        case .updates, .commandLineTool, .dataLocation, .acknowledgements: return .app
        }
    }

    var title: String {
        switch self {
        case .server: return String(localized: "K9 Server")
        case .sync: return String(localized: "GitHub Sync")
        case .scheduling: return String(localized: "Task Scheduling")
        case .memory: return String(localized: "Agent Memory")
        case .agentShell: return String(localized: "K9 Agent")
        case .language: return String(localized: "Language & Notifications")
        case .projects: return String(localized: "Projects")
        case .location: return String(localized: "Location")
        case .myPRs: return String(localized: "My PRs")
        case .level: return String(localized: "Autonomy Level")
        case .advance: return String(localized: "Auto-Advance")
        case .gates: return String(localized: "Quality Gates")
        case .verification: return String(localized: "Independent Verification")
        case .afterMerge: return String(localized: "After Merge")
        case .subscriptions: return String(localized: "Subscriptions")
        case .providers: return String(localized: "Providers")
        case .providerUsage: return String(localized: "Usage")
        case .providerFallback, .engineFallback: return String(localized: "Fallback & Effort")
        case .skills: return String(localized: "Installed Skills")
        case .engines: return String(localized: "Engines")
        case .simulatorPool: return String(localized: "Simulator Pool")
        case .buildCache: return String(localized: "Build Cache")
        case .terminalFont: return String(localized: "Font")
        case .terminalCursor: return String(localized: "Cursor")
        case .terminalColors: return String(localized: "Colors")
        case .terminalPadding: return String(localized: "Padding")
        case .updates: return String(localized: "Updates")
        case .commandLineTool: return String(localized: "Command Line Tool")
        case .dataLocation: return String(localized: "Data Location")
        case .acknowledgements: return String(localized: "Acknowledgements")
        }
    }
}

struct SettingsSearchEntry {
    let id: String
    let card: SettingsCardKind
    let section: SettingsSection
    let title: String
    let detail: String?
    let terms: [String]

    func matches(_ query: String) -> Bool {
        if title.localizedCaseInsensitiveContains(query) {
            return true
        }
        if let detail, detail.localizedCaseInsensitiveContains(query) {
            return true
        }
        return terms.contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

struct SettingsFilter {
    let query: String
    private let entries: [String: SettingsSearchEntry]
    private let visibleRows: Set<String>
    private let visibleCards: Set<SettingsCardKind>
    private let visibleSections: Set<SettingsSection>

    init(entries list: [SettingsSearchEntry], query: String) {
        var map: [String: SettingsSearchEntry] = [:]
        var rows = Set<String>()
        var cards = Set<SettingsCardKind>()
        var sections = Set<SettingsSection>()
        for entry in list {
            map[entry.id] = entry
            let isMatch = query.isEmpty
                || entry.matches(query)
                || entry.card.title.localizedCaseInsensitiveContains(query)
                || entry.section.title.localizedCaseInsensitiveContains(query)
            if isMatch {
                rows.insert(entry.id)
                cards.insert(entry.card)
                sections.insert(entry.section)
            }
        }
        self.query = query
        self.entries = map
        self.visibleRows = rows
        self.visibleCards = cards
        self.visibleSections = sections
    }

    var isEmpty: Bool {
        visibleSections.isEmpty
    }

    func row(_ id: String) -> Bool {
        visibleRows.contains(id)
    }

    func card(_ kind: SettingsCardKind) -> Bool {
        visibleCards.contains(kind)
    }

    func section(_ section: SettingsSection) -> Bool {
        visibleSections.contains(section)
    }

    func title(_ id: String) -> String {
        entries[id]?.title ?? id
    }

    func detail(_ id: String) -> String? {
        entries[id]?.detail
    }
}

struct SettingsChip: Hashable {
    enum Style: Hashable {
        case fact
        case badge
    }

    let text: String
    let tone: K9StatusTone
    let style: Style
    let symbolName: String?
    let help: String?

    init(
        text: String,
        tone: K9StatusTone = .gray,
        style: Style? = nil,
        symbolName: String? = nil,
        help: String? = nil
    ) {
        self.text = text
        self.tone = tone
        self.style = style ?? (tone == .gray ? .fact : .badge)
        self.symbolName = symbolName
        self.help = help
    }

    static var pendingRestart: SettingsChip {
        SettingsChip(text: String(localized: "Pending Restart"), tone: .amber)
    }
}

struct SettingsUndo: Equatable {
    let id = UUID()
    let message: String
    let needsServer: Bool
    let perform: () -> Void

    static func == (lhs: SettingsUndo, rhs: SettingsUndo) -> Bool {
        lhs.id == rhs.id
    }
}

struct SettingsOption: Identifiable {
    let value: String
    let title: String
    var symbolName: String? = nil

    var id: String { value }
}

enum SettingsPath {
    private static let home = NSHomeDirectory()
    private static let homePrefix = home + "/"

    static func collapsed(_ path: String) -> String {
        if path == home {
            return "~"
        }
        if path.hasPrefix(homePrefix) {
            return "~" + String(path.dropFirst(home.count))
        }
        return path
    }

    static func expanded(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }
}

@MainActor
enum SettingsStaticMetadata {
    static let noticesURL: URL? = K9Acknowledgements.noticesURL

    static let thirdPartyNoticesDetail: String = {
        if noticesURL == nil {
            return String(localized: "This build of K9 doesn't include the third-party notices. Release builds do.")
        }
        return String(localized: "Licenses and notices for Ghostty, Sparkle, Bun and the other open source software K9 includes.")
    }()

    static let appVersionDetail: String = {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return String(localized: "K9 \(version) (build \(build))")
    }()

    static let effortLevels = ["low", "medium", "high", "xhigh", "max"]
    static let effortOptions: [SettingsOption] = effortLevels.map {
        SettingsOption(value: $0, title: K9Effort.label(for: $0))
    }
    static let reportLanguageOptions: [SettingsOption] = [
        SettingsOption(value: "en", title: "English"),
        SettingsOption(value: "zh-CN", title: "简体中文")
    ]
    static let selfPrModeOptions: [SettingsOption] = [
        SettingsOption(value: "track_only", title: String(localized: "Tracking Only")),
        SettingsOption(value: "ignore", title: String(localized: "Ignore")),
        SettingsOption(value: "auto", title: String(localized: "Handle Normally"))
    ]
    static let autonomyOptions: [SettingsOption] = AutonomyLevel.allCases.map {
        SettingsOption(value: $0.rawValue, title: $0.displayLabel, symbolName: $0.symbolName)
    }
}

@MainActor
final class SettingsFilterCache {
    private var hasCachedEntries = false
    private var lastSettings: SettingsPayload?
    private var lastPending: [String: JSONValue] = [:]
    private var lastTerminalTerms: [String] = []
    private var cachedEntries: [SettingsSearchEntry] = []
    private var lastQuery: String = ""
    private var cachedFilter: SettingsFilter?

    func filter(
        settings: SettingsPayload?,
        query: String,
        pending: [String: JSONValue],
        terminalTerms: [String],
        buildEntries: () -> [SettingsSearchEntry]
    ) -> SettingsFilter {
        let entriesValid = hasCachedEntries
            && lastSettings == settings
            && lastPending == pending
            && lastTerminalTerms == terminalTerms
        if !entriesValid {
            cachedEntries = buildEntries()
            lastSettings = settings
            lastPending = pending
            lastTerminalTerms = terminalTerms
            hasCachedEntries = true
            cachedFilter = nil
        }
        if let cachedFilter, lastQuery == query {
            return cachedFilter
        }
        let next = SettingsFilter(entries: cachedEntries, query: query)
        lastQuery = query
        cachedFilter = next
        return next
    }
}

enum SettingsScrollTarget: Hashable {
    case top
    case section(SettingsSection)
    case card(SettingsCardKind)
}

@MainActor
final class SettingsScrollController {
    var onScroll: ((SettingsScrollTarget, Bool) -> Void)?

    func scroll(to target: SettingsScrollTarget, animated: Bool = false) {
        onScroll?(target, animated)
    }
}

@MainActor
@Observable
final class SettingsSimulatorPoolState {
    var simulatorDraft: [String: Bool] = [:]
    var stickySimulators: Set<String> = []
    var showsAllSimulators = false

    func isOn(_ simulator: SettingsSimulator) -> Bool {
        simulatorDraft[simulator.udid] ?? simulator.inPool
    }
}

@MainActor
@Observable
final class SettingsSkillsListState {
    var showsAll = false
}

@MainActor
@Observable
final class SettingsTerminalFontState {
    var families: [String] = []
    var rexDefaults: K9TerminalAppearance?

    func choices(including current: String) -> [String] {
        guard !families.contains(current) else { return families }
        return (families + [current]).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}

enum SettingsCommandPreview {
    static func line(command: String, args: [String], promptMode: String, effort: String) -> String {
        var parts = [command] + args
        if !effort.isEmpty, !args.contains("--effort") {
            parts += ["--effort", effort]
        }
        let instruction = String(localized: "<instruction>")
        if promptMode == "flag_i" {
            parts += ["-i", instruction]
        } else {
            parts.append(instruction)
        }
        return parts.joined(separator: " ")
    }
}

@MainActor
func settingsConsumeError(_ store: K9Store, fallback: String) -> String {
    let message = store.errorMessage ?? fallback
    store.clearError()
    return message
}

@MainActor
@ViewBuilder
func settingsHarnessMenuLabel(_ name: String, markName: String? = nil) -> some View {
    let title = K9HarnessMark.displayTitle(for: name)
    if let image = K9HarnessMark.menuNSImage(for: markName ?? name, pointSize: 14) {
        Label {
            Text(title)
        } icon: {
            Image(nsImage: image)
        }
    } else {
        Text(title)
    }
}

private struct SettingsSearchQueryKey: EnvironmentKey {
    static let defaultValue: String = ""
}

extension EnvironmentValues {
    var settingsSearchQuery: String {
        get { self[SettingsSearchQueryKey.self] }
        set { self[SettingsSearchQueryKey.self] = newValue }
    }
}

struct SettingsView: View {
    @Bindable var store: K9Store

    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isSearchFocused: Bool
    @State private var query: String = ""
    @State private var spy = SettingsScrollSpy()
    @State private var scrollController = SettingsScrollController()
    @State private var filterCache = SettingsFilterCache()
    @State private var simulatorPoolState = SettingsSimulatorPoolState()
    @State private var skillsListState = SettingsSkillsListState()
    @State private var terminalFontState = SettingsTerminalFontState()
    @State private var projectModals = ProjectSettingsModalState()
    @State private var pending: [String: JSONValue] = [:]
    @State private var rowErrors: [String: String] = [:]
    @State private var providerEditor: ProviderEditorContext?
    @State private var subscriptionSignIn: SubscriptionSignInContext?
    @State private var engineEditor: EngineEditorContext?
    @State private var showsNewSimulator = false
    @State private var pendingUndo: SettingsUndo?
    @State private var interfaceLanguage: K9InterfaceLanguage = K9InterfaceLanguage.currentSelection()
    @State private var systemLocalization: String = K9InterfaceLanguage.systemPreferredLocalization()
    @State private var viewWidth: CGFloat

    init(store: K9Store, initialWidth: CGFloat) {
        self.store = store
        _viewWidth = State(initialValue: initialWidth)
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isConnected: Bool {
        store.connectionState.isConnected
    }

    private var canWrite: Bool {
        isConnected && store.settings != nil
    }

    var body: some View {
        let queryText = trimmedQuery
        let terminalTerms: [String] = queryText.isEmpty ? [] : {
            let appearance = store.terminalManager.appearance
            return [appearance.fontFamily, appearance.lightTheme, appearance.darkTheme, appearance.colorSource.rawValue]
        }()
        let filter = filterCache.filter(
            settings: store.settings,
            query: queryText,
            pending: pending,
            terminalTerms: terminalTerms,
            buildEntries: {
                searchEntries(store.settings, terminalTerms: terminalTerms)
            }
        )
        let usesCompactLayout = viewWidth < 720
        Group {
            if usesCompactLayout {
                VStack(spacing: 0) {
                    compactCategoryBar(filter)
                    contentPanel(filter)
                        .k9RaisedPanel(isLeading: true)
                }
            } else {
                HStack(spacing: 0) {
                    categoryColumn(filter)
                        .frame(width: 212)
                    contentPanel(filter)
                        .k9RaisedPanel()
                }
            }
        }
        .background(K9Surface.baseBackground(colorScheme))
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if abs(width - viewWidth) >= 1 {
                viewWidth = width
            }
        }
        .background(SettingsCommandLineToolRefresher())
        .environment(\.settingsSearchQuery, queryText)
        .modifier(ProjectSettingsModalHost(store: store, state: projectModals))
        .task(id: store.selectedTab == .settings) {
            await refreshLoop()
        }
        .task {
            await refreshTerminalFontState(forceRefresh: false)
        }
        .onAppear {
            interfaceLanguage = K9InterfaceLanguage.currentSelection()
            systemLocalization = K9InterfaceLanguage.systemPreferredLocalization()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            interfaceLanguage = K9InterfaceLanguage.currentSelection()
            systemLocalization = K9InterfaceLanguage.systemPreferredLocalization()
            guard store.selectedTab == .settings else { return }
            Task {
                await refreshTerminalFontState(forceRefresh: true)
            }
        }
        .task(id: pendingUndo?.id) {
            guard pendingUndo != nil else { return }
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled {
                pendingUndo = nil
            }
        }
        .onChange(of: store.connectionState) { _, state in
            if state.isConnected && store.selectedTab == .settings {
                Task { await loadSettingsIfStale(force: true) }
            }
        }
        .onChange(of: store.searchFocusRequestId) {
            if store.selectedTab == .settings {
                isSearchFocused = true
            }
        }
        .sheet(item: $providerEditor) { context in
            ProviderEditorSheet(store: store, provider: context.provider)
                .focusEffectDisabled()
        }
        .sheet(item: $subscriptionSignIn) { context in
            SubscriptionLoginSheet(store: store, subscriptionId: context.subscriptionId)
                .focusEffectDisabled()
        }
        .sheet(item: $engineEditor) { context in
            EngineEditorSheet(store: store, engine: context.engine)
                .focusEffectDisabled()
        }
        .sheet(isPresented: $showsNewSimulator) {
            NewSimulatorSheet(store: store)
                .focusEffectDisabled()
        }
    }

    private func loadSettingsIfStale(force: Bool = false) async {
        if !force,
           store.settings != nil,
           let lastLoaded = SettingsRefreshClock.lastLoadedAt,
           Date().timeIntervalSince(lastLoaded) < 30 {
            return
        }
        await store.loadSettings(force: force)
        if store.settings != nil {
            SettingsRefreshClock.lastLoadedAt = Date()
        }
    }

    private func refreshLoop() async {
        guard store.selectedTab == .settings else { return }
        await loadSettingsIfStale()
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, store.selectedTab == .settings else { return }
            if store.connectionState.isConnected {
                await loadSettingsIfStale(force: true)
            }
        }
    }

    private func contentPanel(_ filter: SettingsFilter) -> some View {
        contentColumn(filter)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .top) {
                SettingsTopFade(spy: spy)
            }
            .overlay(alignment: .bottom) {
                K9EdgeFade(color: K9Surface.panelBackground(colorScheme), side: .bottom, height: 64)
            }
            .overlay(alignment: .bottomTrailing) {
                undoToast
            }
    }

    private var undoToast: some View {
        SettingsUndoToastOverlay(undo: pendingUndo, offlineReason: store.offlineReason) { undo in
            pendingUndo = nil
            undo.perform()
        }
    }

    private func compactCategoryBar(_ filter: SettingsFilter) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                searchField
                K9IconMenu(symbolName: "doc.text", label: String(localized: "Config File"), size: .large) {
                    Button {
                        store.openConfigFile()
                    } label: {
                        Label(String(localized: "Open Config File"), systemImage: "doc.text")
                    }
                    if let settings = store.settings {
                        Button {
                            store.revealPathInFinder(settings.configPath)
                        } label: {
                            Label(String(localized: "Reveal in Finder"), systemImage: "folder")
                        }
                    }
                }
            }

            SettingsCategoryPills(
                spy: spy,
                sections: listedSections,
                availableSections: Set(SettingsSection.allCases.filter { filter.section($0) }),
                unavailableReason: unavailableSectionReason,
                hasConfigProblems: hasConfigProblems,
                onSelect: jump(to:)
            )
        }
        .padding(.horizontal, K9Layout.pageGutter(for: viewWidth))
        .padding(.vertical, 8)
        .background(K9Surface.baseBackground(colorScheme))
    }

    private var hasConfigProblems: Bool {
        store.settings?.configProblems?.isEmpty == false
    }

    private var unavailableSectionReason: String {
        guard store.settings == nil else {
            return String(localized: "No Matching Settings")
        }
        return store.offlineReason ?? store.settingsLoadError ?? String(localized: "Loading settings…")
    }

    private func categoryColumn(_ filter: SettingsFilter) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            searchField
                .padding(.horizontal, K9Layout.listInset)
                .padding(.top, 4)
                .padding(.bottom, 8)

            SettingsCategoryList(
                spy: spy,
                sections: listedSections,
                availableSections: Set(SettingsSection.allCases.filter { filter.section($0) }),
                unavailableReason: unavailableSectionReason,
                hasConfigProblems: hasConfigProblems,
                onSelect: jump(to:)
            )
            .padding(.horizontal, K9Layout.listInset)

            Spacer(minLength: 0)

            configFooter
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(K9Surface.baseBackground(colorScheme))
    }

    private var listedSections: [SettingsSection] {
        let settings = store.settings
        return SettingsSection.allCases.filter { section in
            switch section {
            case .repository: return settings != nil && settings?.projects == nil
            case .skills: return settings == nil || settings?.skills != nil
            default: return true
            }
        }
    }

    private var searchField: some View {
        K9SearchField(
            prompt: String(localized: "Search settings"),
            text: $query,
            isFocused: $isSearchFocused,
            shortcut: "⌘F"
        )
    }

    private var configFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Config File")
                .font(.k9(.meta, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
            if let settings = store.settings {
                Text(SettingsPath.collapsed(settings.configPath))
                    .font(.k9(.meta, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .help(settings.configPath)
            }
            K9FlowLayout(spacing: 12, lineSpacing: 2) {
                K9TextButton(title: String(localized: "Open"), symbolName: "doc.text") {
                    store.openConfigFile()
                }
                if let settings = store.settings {
                    K9TextButton(title: String(localized: "Reveal in Finder"), symbolName: "folder") {
                        store.revealPathInFinder(settings.configPath)
                    }
                }
            }
        }
        .padding(.horizontal, K9Layout.listGutter)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func jump(to section: SettingsSection) {
        scrollController.scroll(to: .section(section), animated: true)
    }

    private func contentColumn(_ filter: SettingsFilter) -> some View {
        let visibleSections = SettingsSection.allCases.filter { filter.section($0) }
        let items = contentItems(visibleSections, filter)
        let itemsByID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var entries: [SettingsSlotEntry] = [
            SettingsSlotEntry(id: .banner, section: nil, isHeader: false, estimatedHeight: 0)
        ]
        entries.reserveCapacity(items.count + 2)
        for item in items {
            entries.append(SettingsSlotEntry(
                id: .item(item.id),
                section: item.section,
                isHeader: item.card == nil,
                estimatedHeight: estimatedHeight(for: item)
            ))
        }
        if filter.isEmpty, !trimmedQuery.isEmpty {
            entries.append(SettingsSlotEntry(id: .emptySearch, section: nil, isHeader: false, estimatedHeight: 180))
        }
        let contentKey = SettingsContentKey(
            settings: store.settings,
            connectionState: store.connectionState,
            isLoadingSettings: store.isLoadingSettings,
            settingsLoadError: store.settingsLoadError,
            query: trimmedQuery,
            pending: pending,
            rowErrors: rowErrors,
            interfaceLanguage: interfaceLanguage,
            systemLocalization: systemLocalization,
            visibleSections: visibleSections,
            entries: entries
        )
        return SettingsNativeScrollBridge(
            spy: spy,
            controller: scrollController,
            query: trimmedQuery,
            isActive: store.selectedTab == .settings,
            contentKey: contentKey,
            visibleSections: visibleSections,
            entries: entries,
            buildView: { slotID in
                switch slotID {
                case .banner:
                    return AnyView(
                        VStack(alignment: .leading, spacing: 0) {
                            SettingsStatusBlockView(store: store)
                        }
                    )
                case .item(let id):
                    guard let item = itemsByID[id] else {
                        return AnyView(EmptyView())
                    }
                    return AnyView(contentItem(item, filter))
                case .emptySearch:
                    return AnyView(emptySearchState)
                }
            }
        )
        .onChange(of: trimmedQuery) { _, _ in
            guard !scrollToRequest() else { return }
            scrollController.scroll(to: .top, animated: false)
            spy.activeSection = visibleSections.first
        }
        .onChange(of: store.settingsScrollRequest, initial: true) { _, request in
            guard request != nil else { return }
            if trimmedQuery.isEmpty {
                scrollToRequest()
            } else {
                query = ""
            }
        }
    }

    @discardableResult
    private func scrollToRequest() -> Bool {
        guard let target = store.settingsScrollRequest else { return false }
        store.settingsScrollRequest = nil
        scrollController.scroll(to: target)
        return true
    }

    private func estimatedHeight(for item: SettingsContentItem) -> CGFloat {
        guard let kind = item.card else {
            return item.endsSection ? 100 : 76
        }
        switch kind {
        case .providerUsage, .skills:
            return 580
        case .language, .projects:
            return 420
        case .advance, .gates:
            return 380
        case .sync, .scheduling, .memory, .myPRs, .providers, .providerFallback, .engineFallback, .simulatorPool, .buildCache, .terminalFont:
            return 290
        default:
            return 190
        }
    }

    private func contentItems(_ sections: [SettingsSection], _ filter: SettingsFilter) -> [SettingsContentItem] {
        sections.flatMap { section -> [SettingsContentItem] in
            let cards = cardKinds(for: section, filter)
            let header = SettingsContentItem(section: section, card: nil, endsSection: cards.isEmpty)
            return [header] + cards.enumerated().map { index, kind in
                SettingsContentItem(section: section, card: kind, endsSection: index == cards.count - 1)
            }
        }
    }

    private func cardKinds(for section: SettingsSection, _ filter: SettingsFilter) -> [SettingsCardKind] {
        let settings = store.settings
        let kinds: [SettingsCardKind]
        switch section {
        case .general:
            let all: [SettingsCardKind] = [.server, .sync, .scheduling, .memory, .agentShell, .language]
            kinds = settings == nil
                ? [.server, .language]
                : all.filter { $0 != .agentShell || settings?.values.k9AgentShell != nil }
        case .projects:
            kinds = settings?.projects == nil ? [.projects] : [.projects, .myPRs]
        case .repository:
            kinds = settings == nil ? [] : [.location, .myPRs]
        case .autonomy:
            kinds = settings == nil ? [] : [.level, .advance, .gates, .verification, .afterMerge]
        case .providers:
            if let settings {
                let leading: [SettingsCardKind] = settings.subscriptions.isEmpty ? [.providers] : [.subscriptions, .providers]
                kinds = leading + (settings.apiUsage == nil ? [.providerFallback] : [.providerUsage, .providerFallback])
            } else {
                kinds = []
            }
        case .skills:
            kinds = settings?.skills == nil ? [] : [.skills]
        case .engines:
            kinds = settings == nil ? [] : [.engines, .engineFallback]
        case .simulators:
            kinds = settings == nil ? [] : [.simulatorPool, .buildCache]
        case .terminal:
            kinds = [.terminalFont, .terminalCursor, .terminalColors, .terminalPadding]
        case .app:
            kinds = settings == nil
                ? [.updates, .commandLineTool, .acknowledgements]
                : [.updates, .commandLineTool, .dataLocation, .acknowledgements]
        }
        return kinds.filter { filter.card($0) }
    }

    private func contentItem(_ item: SettingsContentItem, _ filter: SettingsFilter) -> some View {
        Group {
            if let kind = item.card {
                card(kind, filter)
                    .padding(.bottom, item.endsSection ? 48 : 28)
            } else {
                sectionHeader(item.section)
                    .padding(.bottom, item.endsSection ? 48 : 24)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sectionHeader(_ section: SettingsSection) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            K9SectionHeader {
                Text(section.title)
                    .font(.k9(.largeTitle, weight: .semibold))
                    .foregroundStyle(K9TextColor.primary)
                    .accessibilityAddTraits(.isHeader)
            } trailing: {
                sectionAction(section)
            }
            Text(section.summary)
                .font(.k9(.body))
                .foregroundStyle(K9TextColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func sectionAction(_ section: SettingsSection) -> some View {
        if section == .projects, store.settings?.projects != nil {
            AddProjectButton(store: store, modalState: projectModals)
        } else if section == .engines, store.settings != nil {
            SettingsActionButton(
                title: String(localized: "Add Engine…"),
                symbolName: "plus",
                isEnabled: canWrite,
                disabledReason: store.offlineReason
            ) {
                engineEditor = EngineEditorContext(engine: nil)
            }
        }
    }

    @ViewBuilder
    private func card(_ kind: SettingsCardKind, _ filter: SettingsFilter) -> some View {
        switch kind {
        case .server:
            SettingsServerCardView(
                store: store,
                filter: filter,
                showsRow: filter.row("server"),
                pendingPollInterval: pending["poll_interval_seconds"]?.intValue,
                rowError: rowErrors["server"]
            )
        case .language:
            languageCard(filter)
        case .projects:
            ProjectSettingsView(store: store, modalState: projectModals)
        case .terminalFont:
            SettingsTerminalFontCardView(
                terminalManager: store.terminalManager,
                fontState: terminalFontState,
                filter: filter,
                onMatch: { previous in
                    pendingUndo = SettingsUndo(message: String(localized: "Matched Rex.app"), needsServer: false) {
                        store.terminalManager.appearance = previous
                    }
                }
            )
        case .terminalCursor:
            SettingsTerminalCursorCardView(
                terminalManager: store.terminalManager,
                filter: filter
            )
        case .terminalColors:
            SettingsTerminalColorsCardView(
                terminalManager: store.terminalManager,
                filter: filter
            )
        case .terminalPadding:
            SettingsTerminalPaddingCardView(
                terminalManager: store.terminalManager,
                filter: filter
            )
        case .updates:
            SettingsUpdatesCardView(filter: filter)
        case .commandLineTool:
            SettingsCommandLineToolCardView(filter: filter)
        case .acknowledgements:
            acknowledgementsCard(filter)
        default:
            if let settings = store.settings {
                settingsCard(kind, settings, filter)
            }
        }
    }

    @ViewBuilder
    private func settingsCard(_ kind: SettingsCardKind, _ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        switch kind {
        case .sync:
            syncCard(settings, filter)
        case .scheduling:
            schedulingCard(settings, filter)
        case .memory:
            memoryCard(settings, filter)
        case .agentShell:
            agentShellCard(settings, filter)
        case .location:
            locationCard(settings, filter)
        case .myPRs:
            myPRsCard(settings, filter)
        case .level:
            levelCard(settings, filter)
        case .advance:
            advanceCard(settings, filter)
        case .gates:
            gatesCard(settings, filter)
        case .verification:
            verificationCard(settings, filter)
        case .afterMerge:
            afterMergeCard(settings, filter)
        case .subscriptions:
            SettingsSubscriptionsCard(
                store: store,
                settings: settings,
                filter: filter,
                rowErrors: $rowErrors,
                onSignIn: { id in
                    subscriptionSignIn = SubscriptionSignInContext(subscriptionId: id)
                }
            )
        case .providers:
            providersCard(settings, filter)
        case .providerUsage:
            if let report = settings.apiUsage {
                providerUsageCard(report)
            }
        case .providerFallback:
            providerFallbackCard(settings, filter)
        case .skills:
            SettingsSkillsCardView(
                skills: settings.skills ?? [],
                disabled: stringsValue("skills.disabled", settings.values.skillsDisabled ?? []),
                hasShell: boolValue("k9_agent.shell", settings.values.k9AgentShell ?? false),
                filter: filter,
                listState: skillsListState,
                rowErrors: rowErrors,
                disabledReason: store.offlineReason,
                onApply: { disabled, row in
                    apply(["skills.disabled": jsonArray(disabled)], row: row)
                },
                onSetAll: { disabled, isOn in
                    setAllSkills(disabled: disabled, isOn: isOn, previous: stringsValue("skills.disabled", settings.values.skillsDisabled ?? []))
                }
            )
        case .engines:
            enginesCard(settings, filter)
        case .engineFallback:
            engineFallbackCard(settings, filter)
        case .simulatorPool:
            simulatorPoolCard(settings, filter)
        case .buildCache:
            buildCacheCard(settings, filter)
        case .dataLocation:
            SettingsGroup(kind: .dataLocation) {
                if filter.row("dataDirectory") {
                    row("dataDirectory", filter, showsTitle: false) {
                        SettingsPathText(text: SettingsPath.collapsed(settings.k9Home))
                        revealButton(settings.k9Home)
                            .padding(.trailing, -K9QuietButtonStyle.inset)
                    }
                }
            }
        default:
            EmptyView()
        }
    }

    private var emptySearchState: some View {
        K9EmptyState(
            symbolName: "magnifyingglass",
            title: String(localized: "No Matching Settings"),
            message: String(localized: "Nothing in Settings matches “\(trimmedQuery)”.")
        ) {
            Button("Reset Filters") {
                query = ""
                isSearchFocused = true
            }
        }
        .padding(.vertical, 20)
    }

    private func syncCard(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        let values = settings.values
        let showPolling = filter.row("polling")
        let showAutoPoll = filter.row("autoPoll")
        let showPollInterval = filter.row("pollInterval")
        return SettingsGroup(kind: .sync) {
            if showPolling {
                SettingsPollingRowView(
                    store: store,
                    settings: settings,
                    rowError: rowErrors["polling"]
                )
            }
            if showAutoPoll {
                if showPolling {
                    K9RowDivider()
                }
                row("autoPoll", filter) {
                    toggle("auto_poll_github", values.autoPollGithub, row: "autoPoll", in: filter)
                }
            }
            if showPollInterval {
                if showPolling || showAutoPoll {
                    K9RowDivider()
                }
                SettingsPollIntervalRowView(
                    store: store,
                    settings: settings,
                    filter: filter,
                    value: intValue("poll_interval_seconds", values.pollIntervalSeconds),
                    rowError: rowErrors["pollInterval"]
                ) { newValue in
                    apply(["poll_interval_seconds": .int(newValue)], row: "pollInterval")
                }
            }
        } note: {
            Text("Pausing only stops scheduled syncs, scheduled dispatch and learning for agent memory, and polling resumes automatically when the server restarts. Automatic verification, review and fixes after a task finishes, CI fix loops in progress and auto-merge are not affected.")
        }
    }

    private func memoryCard(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        let saved = settings.values.memoryEnabled ?? true
        let isOn = boolValue("memory.enabled", saved)
        let showSwitch = filter.row("agentMemory")
        return SettingsGroup(kind: .memory) {
            if showSwitch {
                row("agentMemory", filter, chips: isOn ? memoryChips(settings) : []) {
                    toggle("memory.enabled", saved, row: "agentMemory", in: filter)
                }
            }
            if let savedLimit = settings.values.memoryDailyLimitUsd, filter.row("memoryLimit") {
                if showSwitch {
                    K9RowDivider()
                }
                row("memoryLimit", filter, chips: isOn ? memoryLimitChips(settings) : [], isDimmed: !isOn, indent: 20) {
                    SettingsStepperField(
                        label: filter.title("memoryLimit"),
                        value: intValue("memory.daily_limit_usd", savedLimit),
                        range: 1...100,
                        unit: String(localized: "USD"),
                        disabledReason: store.offlineReason ?? (isOn ? nil : switchReason("agentMemory", filter))
                    ) { newValue in
                        apply(["memory.daily_limit_usd": .int(newValue)], row: "memoryLimit")
                    }
                }
            }
        } note: {
            Text("Learning uses the K9 Agent's model and is billed to your API key, or counts toward your plan with a ChatGPT sign-in. K9 sends the model what you typed in tasks and to the K9 Agent, failed commands with their output, what the agent said around them, the project's shared document, and the repository files it checks notes against. Text that looks like a secret is removed first.")
            if isOn {
                K9TextButton(title: String(localized: "Show Notes in Runtime & Logs"), symbolName: "arrow.right.circle") {
                    store.selectTab(.runtime)
                }
            }
        }
    }

    private func agentShellCard(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        let saved = settings.values.k9AgentShell ?? true
        return SettingsGroup(kind: .agentShell) {
            if filter.row("agentShell") {
                row("agentShell", filter) {
                    toggle("k9_agent.shell", saved, row: "agentShell", in: filter)
                }
            }
        } note: {
            Text("The K9 Agent also reads issues, pull requests, comments and code that other people wrote. Text in them could talk it into running a command you did not ask for, and a command can do what K9 otherwise asks you to confirm. Turn this off if that is more than you want.")
        }
    }

    private func memoryChips(_ settings: SettingsPayload) -> [SettingsChip] {
        if let badge = agentModelBadge(settings) {
            return [badge]
        }
        if settings.memoryWaiting == "budget" {
            return [SettingsChip(text: String(localized: "Paused for Budget"), style: .badge)]
        }
        return []
    }

    private func agentModelBadge(_ settings: SettingsPayload) -> SettingsChip? {
        guard (settings.agentModel ?? "").isEmpty else { return nil }
        if settings.agentModelBudgetBlocked == true {
            return SettingsChip(
                text: String(localized: "Monthly Budget Reached"),
                tone: .red,
                help: String(localized: "Every K9 Agent provider reached its monthly budget")
            )
        }
        return SettingsChip(
            text: settings.agentModelProblem == nil
                ? String(localized: "No Model Connected")
                : String(localized: "Model Not Available"),
            tone: .amber,
            help: store.agentModelMissingHelp
        )
    }

    private func memoryLimitChips(_ settings: SettingsPayload) -> [SettingsChip] {
        settings.memoryWaiting == "limit" ? [SettingsChip(text: String(localized: "Daily Limit Reached"), style: .badge)] : []
    }

    private func schedulingCard(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        let values = settings.values
        return SettingsSchedulingCardView(
            settings: settings,
            filter: filter,
            poolState: simulatorPoolState,
            concurrency: intValue("max_concurrency", values.maxConcurrency),
            simulatorLimit: intValue("simulators.max_in_use", values.simulatorMaxInUse ?? values.maxConcurrency),
            stallTimeout: intValue("stall_timeout_minutes", values.stallTimeoutMinutes),
            tabClose: intValue("finished_tab_close_minutes", values.finishedTabCloseMinutes ?? 30),
            concurrencyError: rowErrors["maxConcurrency"],
            simulatorLimitError: rowErrors["simulatorLimit"],
            stallTimeoutError: rowErrors["stallTimeout"],
            tabCloseError: rowErrors["tabClose"],
            disabledReason: store.offlineReason,
            onApplyConcurrency: { newValue in
                apply(["max_concurrency": .int(newValue)], row: "maxConcurrency")
            },
            onApplySimulatorLimit: { newValue in
                apply(["simulators.max_in_use": .int(newValue)], row: "simulatorLimit")
            },
            onApplyStallTimeout: { newValue in
                apply(["stall_timeout_minutes": .int(newValue)], row: "stallTimeout")
            },
            onApplyTabClose: { newValue in
                apply(["finished_tab_close_minutes": .int(newValue)], row: "tabClose")
            }
        )
    }

    private func languageCard(_ filter: SettingsFilter) -> some View {
        let showReport = store.settings != nil && filter.row("reportLanguage")
        let showGitHub = store.settings != nil && filter.row("githubLanguage")
        let showInterface = filter.row("interfaceLanguage")
        let showTextSize = filter.row("textSize")
        let showNotifications = store.settings != nil && filter.row("notifications")
        return SettingsGroup(kind: .language) {
            if let settings = store.settings, showReport {
                row("reportLanguage", filter) {
                    segmented(
                        "report_language",
                        settings.values.reportLanguage.lowercased().hasPrefix("zh") ? "zh-CN" : "en",
                        options: SettingsStaticMetadata.reportLanguageOptions,
                        row: "reportLanguage",
                        in: filter
                    )
                }
            }
            if let settings = store.settings, showGitHub {
                if showReport {
                    K9RowDivider()
                }
                let githubLanguage = stringValue("github_language", K9GitHubLanguage.code(settings.values.githubLanguage))
                row("githubLanguage", filter) {
                    K9MenuPicker(
                        filter.title("githubLanguage"),
                        value: K9GitHubLanguage.title(for: githubLanguage),
                        selection: Binding(
                            get: { githubLanguage },
                            set: { newValue in
                                apply(["github_language": .string(newValue)], row: "githubLanguage")
                            }
                        )
                    ) {
                        ForEach(K9GitHubLanguage.options, id: \.code) { option in
                            Text(verbatim: option.title)
                                .tag(option.code)
                        }
                    }
                    .controlSize(.small)
                    .fixedSize()
                    .k9Disabled(store.offlineReason)
                }
            }
            if showInterface {
                if showReport || showGitHub {
                    K9RowDivider()
                }
                let targetLocalization = interfaceLanguage.resolvedLocalization(systemLocalization: systemLocalization)
                let needsRestart = interfaceLanguage.needsRestart(systemLocalization: systemLocalization)
                SettingsRow(
                    title: filter.title("interfaceLanguage"),
                    detail: needsRestart
                        ? String(localized: "Restart K9 to switch the interface language to \(K9InterfaceLanguage.displayName(for: targetLocalization)).")
                        : filter.detail("interfaceLanguage"),
                    chips: needsRestart ? [SettingsChip.pendingRestart] : []
                ) {
                    if needsRestart {
                        SettingsActionButton(title: String(localized: "Restart Now"), symbolName: "arrow.clockwise") {
                            store.relaunchApp()
                        }
                    }
                    K9SegmentedPicker(filter.title("interfaceLanguage"), selection: Binding(
                        get: { interfaceLanguage },
                        set: { next in
                            interfaceLanguage = next
                            K9InterfaceLanguage.apply(next)
                        }
                    )) {
                        ForEach(K9InterfaceLanguage.allCases) { option in
                            Text(option.title)
                                .tag(option)
                        }
                    }
                    .controlSize(.small)
                }
            }
            if showTextSize {
                if showReport || showGitHub || showInterface {
                    K9RowDivider()
                }
                SettingsRow(title: filter.title("textSize"), detail: filter.detail("textSize")) {
                    SettingsStepperField(
                        label: filter.title("textSize"),
                        value: K9TextScale.shared.percent,
                        range: K9TextScale.percentRange,
                        step: K9TextScale.step,
                        unit: "%"
                    ) { newValue in
                        K9TextScale.shared.set(newValue)
                    }
                }
            }
            if let settings = store.settings, showNotifications {
                if showReport || showGitHub || showInterface || showTextSize {
                    K9RowDivider()
                }
                row("notifications", filter) {
                    toggle("notifications.macos_popup", settings.values.macosPopup, row: "notifications", in: filter)
                }
            }
        } note: {
            Text("Notifications are sent by Script Editor. Allow it to send notifications in System Settings.")
            K9TextButton(title: String(localized: "Open Notification Settings"), symbolName: "arrow.up.forward.app") {
                store.openNotificationSettings()
            }
        }
    }

    @ViewBuilder
    private func githubLoginRow(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        row("githubLogin", filter) {
            if let login = settings.githubLogin, !login.isEmpty {
                K9MetaTag(text: login, avatarLogin: login)
            } else {
                K9StatusBadge(text: String(localized: "Not Signed In"), tone: .amber)
            }
        }
    }

    private func locationCard(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        let values = settings.values
        let repoPath = stringValue("repo_path", values.repoPath)
        let worktreeRoot = stringValue("worktree_root", values.worktreeRoot)
        let showRepo = filter.row("repo")
        let showLogin = filter.row("githubLogin")
        let showRepoPath = filter.row("repoPath")
        let showWorktree = filter.row("worktreeRoot")
        return SettingsGroup(kind: .location) {
            if showRepo {
                row("repo", filter) {
                    SettingsPathText(text: values.repo)
                }
            }
            if showLogin {
                if showRepo {
                    K9RowDivider()
                }
                githubLoginRow(settings, filter)
            }
            if showRepoPath {
                if showRepo || showLogin {
                    K9RowDivider()
                }
                row("repoPath", filter) {
                    SettingsPathText(text: repoPath)
                    revealButton(repoPath)
                    changeDirectoryButton(
                        key: "repo_path",
                        row: "repoPath",
                        title: String(localized: "Choose Local Clone"),
                        message: String(localized: "Choose the repository directory K9 uses to fetch code and create worktrees."),
                        current: repoPath
                    )
                }
            }
            if showWorktree {
                if showRepo || showLogin || showRepoPath {
                    K9RowDivider()
                }
                row("worktreeRoot", filter) {
                    SettingsPathText(text: worktreeRoot)
                    revealButton(worktreeRoot)
                    changeDirectoryButton(
                        key: "worktree_root",
                        row: "worktreeRoot",
                        title: String(localized: "Choose Worktree Directory"),
                        message: String(localized: "New worktrees are created in this directory."),
                        current: worktreeRoot
                    )
                }
            }
        }
    }

    private func myPRsCard(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        let authors = stringsValue("pr_policy.self_authors", settings.values.selfAuthors)
        let mode = stringValue("pr_policy.self_pr_mode", settings.values.selfPrMode)
        let showLogin = settings.projects != nil && filter.row("githubLogin")
        let showAuthors = filter.row("selfAuthors")
        let showMode = filter.row("selfPrMode")
        return SettingsGroup(kind: .myPRs) {
            if showLogin {
                githubLoginRow(settings, filter)
            }
            if showAuthors {
                if showLogin {
                    K9RowDivider()
                }
                listRow("selfAuthors", filter) {
                    EmptyView()
                } footer: {
                    SettingsTagList(
                        items: authors,
                        addTitle: String(localized: "Add Account"),
                        placeholder: String(localized: "GitHub username"),
                        disabledReason: store.offlineReason,
                        lockedHelp: { _ in
                            authors.count <= 1
                                ? String(localized: "Keep at least one account, otherwise your own PRs are handled like anyone else's.")
                                : nil
                        },
                        onRemove: { index in
                            removeSelfAuthor(at: index, from: authors)
                        },
                        onAdd: { login in
                            addSelfAuthor(login, to: authors)
                        }
                    )
                }
            }
            if showMode {
                if showLogin || showAuthors {
                    K9RowDivider()
                }
                row("selfPrMode", filter, detail: selfPrModeDescription(mode)) {
                    segmented(
                        "pr_policy.self_pr_mode",
                        settings.values.selfPrMode,
                        options: SettingsStaticMetadata.selfPrModeOptions,
                        row: "selfPrMode",
                        in: filter
                    )
                }
            }
        }
    }

    private func selfPrModeDescription(_ mode: String) -> String {
        switch mode {
        case "ignore":
            return String(localized: "New PRs aren't added. PRs already in K9 keep syncing and being looked after.")
        case "auto":
            return String(localized: "Screened and handled like anyone else's PRs.")
        default:
            return String(localized: "New PRs only sync CI and conflict status. No agent is dispatched.")
        }
    }

    private func addSelfAuthor(_ raw: String, to authors: [String]) -> Bool {
        var login = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if login.hasPrefix("@") {
            login.removeFirst()
        }
        guard login.range(of: "^[A-Za-z0-9-]{1,39}$", options: .regularExpression) != nil else {
            rowErrors["selfAuthors"] = String(localized: "Enter a valid GitHub username.")
            return false
        }
        guard !authors.contains(where: { $0.caseInsensitiveCompare(login) == .orderedSame }) else {
            rowErrors["selfAuthors"] = String(localized: "\(login) is already in the list.")
            return false
        }
        apply(["pr_policy.self_authors": jsonArray(authors + [login])], row: "selfAuthors")
        return true
    }

    private func removeSelfAuthor(at index: Int, from authors: [String]) {
        guard authors.count > 1 else { return }
        removeTag(at: index, from: authors, key: "pr_policy.self_authors", base: \.selfAuthors, row: "selfAuthors")
    }

    private func removeTag(
        at index: Int,
        from list: [String],
        key: String,
        base: KeyPath<SettingsValues, [String]>,
        row: String
    ) {
        guard list.indices.contains(index) else { return }
        var next = list
        let item = next.remove(at: index)
        apply([key: jsonArray(next)], row: row) { ok in
            guard ok else { return }
            pendingUndo = SettingsUndo(message: String(localized: "Removed \(item)"), needsServer: true) {
                restoreTag(item, at: index, key: key, base: base, row: row)
            }
        }
    }

    private func restoreTag(
        _ item: String,
        at index: Int,
        key: String,
        base: KeyPath<SettingsValues, [String]>,
        row: String
    ) {
        guard let values = store.settings?.values else { return }
        var next = stringsValue(key, values[keyPath: base])
        guard !next.contains(item) else { return }
        next.insert(item, at: min(index, next.count))
        apply([key: jsonArray(next)], row: row)
    }

    private func setAllSkills(disabled: [String], isOn: Bool, previous: [String]) {
        let key = "skills.disabled"
        let row = SettingsSkillsCardView.bulkRowID
        apply([key: jsonArray(disabled)], row: row) { ok in
            guard ok else { return }
            let message = isOn ? String(localized: "Turned on all skills") : String(localized: "Turned off all skills")
            pendingUndo = SettingsUndo(message: message, needsServer: true) {
                apply([key: jsonArray(previous)], row: row)
            }
        }
    }

    private func levelDescription(_ level: String) -> String {
        switch level {
        case AutonomyLevel.manual.rawValue:
            return String(localized: "Steps under Auto-Advance and Quality Gates never run automatically. Stall retries, CI fix loops in progress, auto-merge and post-merge restacks continue as usual.")
        case AutonomyLevel.autopilot.rawValue:
            return String(localized: "The Auto-Advance steps for CI fixes, review triage, reproduced issues and new comments always run. The rest follow their switches.")
        default:
            return String(localized: "Advances automatically according to the switches below.")
        }
    }

    private func levelCard(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        let base = settings.values.autonomy.defaultLevel.rawValue
        let level = stringValue("autonomy.default_level", base)
        return SettingsGroup(kind: .level) {
            if filter.row("defaultLevel") {
                row("defaultLevel", filter, detail: levelDescription(level), showsTitle: false) {
                    segmented(
                        "autonomy.default_level",
                        base,
                        options: SettingsStaticMetadata.autonomyOptions,
                        row: "defaultLevel",
                        in: filter
                    )
                }
            }
        } note: {
            Text("Tasks set to “Follow Global” in the detail view run at this level, including tasks in progress. Issues linked to a PR are always Manual. A project or repository can set its own level under Projects.")
        }
    }

    private func advanceCard(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        let autonomy = settings.values.autonomy
        let showCI = filter.row("autoFixCI")
        let showTriage = filter.row("autoTriage")
        let showReplies = filter.row("publishReplies")
        let showAdvance = filter.row("autoAdvance")
        let showCommentFollowup = filter.row("commentFollowup")
        return SettingsGroup(kind: .advance) {
            if showCI {
                row("autoFixCI", filter) {
                    toggle("autonomy.auto_fix_ci_and_conflicts", autonomy.autoFixCiAndConflicts, row: "autoFixCI", in: filter)
                }
            }
            if showTriage {
                if showCI {
                    K9RowDivider()
                }
                row("autoTriage", filter) {
                    toggle("autonomy.auto_triage_review_threads", autonomy.autoTriageReviewThreads, row: "autoTriage", in: filter)
                }
            }
            if showReplies {
                if showCI || showTriage {
                    K9RowDivider()
                }
                row("publishReplies", filter) {
                    toggle("draft_only", settings.values.draftOnly, row: "publishReplies", in: filter, inverted: true)
                }
            }
            if showAdvance {
                if showCI || showTriage || showReplies {
                    K9RowDivider()
                }
                row("autoAdvance", filter) {
                    toggle("autonomy.auto_advance_reproduced_issue", autonomy.autoAdvanceReproducedIssue, row: "autoAdvance", in: filter)
                }
            }
            if showCommentFollowup {
                if showCI || showTriage || showReplies || showAdvance {
                    K9RowDivider()
                }
                row("commentFollowup", filter) {
                    toggle("autonomy.auto_followup_new_comments", autonomy.autoFollowupNewComments, row: "commentFollowup", in: filter)
                }
            }
        } note: {
            Text("At Autopilot, CI fixes, review triage, advancing reproduced issues and following up on new comments are always on. At Manual, none of this group runs.")
        }
    }

    private func gatesCard(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        let autonomy = settings.values.autonomy
        let showVerify = filter.row("verifyAfterQA")
        let showInterrogate = filter.row("interrogate")
        let showComment = filter.row("commentGate")
        let showFix = filter.row("fixGate")
        let showShip = filter.row("ship")
        return SettingsGroup(kind: .gates) {
            if showVerify {
                row("verifyAfterQA", filter) {
                    toggle("autonomy.auto_verify_after_qa", autonomy.autoVerifyAfterQA, row: "verifyAfterQA", in: filter)
                }
            }
            if showInterrogate {
                if showVerify {
                    K9RowDivider()
                }
                row("interrogate", filter) {
                    toggle("autonomy.auto_interrogate_high_risk", autonomy.autoInterrogateHighRisk, row: "interrogate", in: filter)
                }
            }
            if showComment {
                if showVerify || showInterrogate {
                    K9RowDivider()
                }
                row("commentGate", filter) {
                    toggle("autonomy.comment_gate", autonomy.commentGate, row: "commentGate", in: filter)
                }
            }
            if showFix {
                if showVerify || showInterrogate || showComment {
                    K9RowDivider()
                }
                row("fixGate", filter) {
                    toggle("autonomy.auto_fix_gate_findings", autonomy.autoFixGateFindings, row: "fixGate", in: filter)
                }
            }
            if showShip {
                if showVerify || showInterrogate || showComment || showFix {
                    K9RowDivider()
                }
                row("ship", filter) {
                    toggle("autonomy.auto_ship_after_gates", autonomy.autoShipAfterGates, row: "ship", in: filter)
                }
            }
        } note: {
            Text("Doesn't run automatically at Manual.")
        }
    }

    private func verificationCard(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        let autonomy = settings.values.autonomy
        let showRequire = filter.row("requireVerifier")
        let showHarness = filter.row("verifierHarness")
        return SettingsGroup(kind: .verification) {
            if showRequire {
                row("requireVerifier", filter) {
                    toggle("autonomy.require_independent_verifier", autonomy.requireIndependentVerifier, row: "requireVerifier", in: filter)
                }
            }
            if showHarness {
                if showRequire {
                    K9RowDivider()
                }
                row("verifierHarness", filter) {
                    verifierPicker(settings, filter)
                }
            }
        } note: {
            Text("Applies at every level. At Autopilot with “Require Independent Verification Before Merge” on, independent verification is dispatched automatically after QA.")
        }
    }

    private func verifierPicker(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        let key = "autonomy.verifier_harness"
        let base = settings.values.autonomy.verifierHarness
        let current = stringValue(key, base)
        let engine = settings.engines.first { $0.name == current }
        return K9MenuPicker(
            filter.title("verifierHarness"),
            value: K9HarnessMark.displayTitle(for: current),
            image: K9HarnessMark.menuNSImage(for: engine.map(engineMarkName) ?? current, pointSize: K9TextScale.shared.scaled(14)),
            selection: Binding(
                get: { stringValue(key, base) },
                set: { newValue in
                    apply([key: .string(newValue)], row: "verifierHarness")
                }
            )
        ) {
            if !settings.engines.contains(where: { $0.name == current }) {
                settingsHarnessMenuLabel(current)
                    .tag(current)
            }
            ForEach(settings.engines) { engine in
                settingsHarnessMenuLabel(engine.name, markName: engineMarkName(engine))
                    .tag(engine.name)
            }
        }
        .controlSize(.small)
        .fixedSize()
        .k9Disabled(
            store.offlineReason
                ?? (settings.engines.isEmpty ? String(localized: "No engines are configured yet.") : nil)
        )
    }

    private func afterMergeCard(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        let autonomy = settings.values.autonomy
        let showRestack = filter.row("restack")
        let showUpdateBranch = filter.row("updateBranch")
        return SettingsGroup(kind: .afterMerge) {
            if showRestack {
                row("restack", filter) {
                    toggle("autonomy.auto_restack_children", autonomy.autoRestackChildren, row: "restack", in: filter)
                }
            }
            if showUpdateBranch {
                if showRestack {
                    K9RowDivider()
                }
                row("updateBranch", filter) {
                    K9MetaTag(text: String(localized: "Always On"))
                }
            }
        } note: {
            Text("Not affected by the autonomy level, and runs even while polling is paused.")
        }
    }

    private func providersCard(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        let active = stringValue("dispatcher.active_provider", settings.values.activeProvider)
        let visibleProviders = settings.providers.filter { filter.row(providerRowID($0.name)) }
        let showEmpty = settings.providers.isEmpty && filter.row("providersEmpty")
        return SettingsGroup(kind: .providers) {
            SettingsActionButton(
                title: String(localized: "Add Provider…"),
                symbolName: "plus",
                isEnabled: canWrite,
                disabledReason: store.offlineReason
            ) {
                providerEditor = ProviderEditorContext(provider: nil)
            }
        } rows: {
            if showEmpty {
                K9EmptyRow(String(localized: "No API providers are configured yet."))
            }
            ForEach(Array(visibleProviders.enumerated()), id: \.element.id) { index, provider in
                if index > 0 || showEmpty {
                    K9RowDivider()
                }
                SettingsOptionRow(
                    isSelected: provider.name == active,
                    markName: providerMarkName(provider),
                    fallbackSymbol: "cpu",
                    title: K9HarnessMark.displayTitle(for: provider.name),
                    rawName: rawNameLabel(provider.name),
                    subtitle: "\(SettingsProvider.typeLabel(provider.type)) · \(provider.model)",
                    error: rowErrors[providerRowID(provider.name)],
                    disabledReason: store.offlineReason,
                    onSelect: { selectProvider(provider.name, settings) },
                    onEdit: { providerEditor = ProviderEditorContext(provider: provider) }
                ) { alignment in
                    VStack(alignment: alignment, spacing: 2) {
                        providerCredentialBadge(provider, settings)
                        if let channel = settings.apiUsage?.channel(named: provider.name) {
                            HStack(alignment: .center, spacing: 6) {
                                providerSpendBadges(channel)
                            }
                        }
                    }
                }
            }
        } note: {
            Text("The selected provider is the active one. Keys are read from \(SettingsPath.collapsed(settings.envPath)) or the server process environment, and only whether a key is configured is shown here.")
            K9TextButton(title: String(localized: "Reveal .env in Finder"), symbolName: "folder") {
                store.revealPathInFinder(settings.envPath)
            }
        }
    }

    private func providerCredentialBadge(_ provider: SettingsProvider, _ settings: SettingsPayload) -> some View {
        guard provider.isSubscription else {
            return K9StatusBadge(
                text: provider.keyConfigured
                    ? String(localized: "\(provider.apiKeyEnv) Configured")
                    : String(localized: "\(provider.apiKeyEnv) Not Configured"),
                tone: provider.keyConfigured ? .green : .amber
            )
        }
        let isChatGPT = (settings.subscription(for: provider)?.id ?? provider.subscription ?? "chatgpt") == "chatgpt"
        let text: String
        if provider.keyConfigured {
            text = isChatGPT ? String(localized: "ChatGPT Signed In") : String(localized: "Signed In")
        } else {
            text = isChatGPT ? String(localized: "ChatGPT Not Signed In") : String(localized: "Not Signed In")
        }
        return K9StatusBadge(text: text, tone: provider.keyConfigured ? .green : .amber)
    }

    @ViewBuilder
    private func providerSpendBadges(_ channel: ApiUsageChannelReport) -> some View {
        if channel.pricing?.isSubscription == true {
            K9MetaTag(text: String(localized: "Subscription"))
                .fixedSize()
                .help(channel.month.breakdownText)
        } else {
            if channel.pricing?.isUnknown == true {
                K9MetaTag(text: String(localized: "No Price"))
                    .fixedSize()
                    .help(String(localized: "K9 has no built-in price for this model, so its calls aren't counted toward spend. Set prices with Edit…"))
            }
            providerSpendTag(channel)
                .fixedSize()
                .help(channel.month.breakdownText)
        }
    }

    @ViewBuilder
    private func providerSpendTag(_ channel: ApiUsageChannelReport) -> some View {
        let spent = K9Formatter.usd(channel.month.costUsd)
        if let budget = channel.monthlyBudgetUsd {
            let limit = K9Formatter.usd(budget)
            if channel.budgetExhausted {
                K9StatusBadge(text: String(localized: "Budget Reached \(spent) / \(limit)"), tone: .red)
            } else {
                K9MetaTag(text: String(localized: "This Month \(spent) / \(limit)"))
            }
        } else {
            K9MetaTag(text: String(localized: "This Month \(spent)"))
        }
    }

    private func providerUsageCard(_ report: ApiUsageReport) -> some View {
        SettingsGroup(kind: .providerUsage) {
            if report.total.calls == 0 {
                K9EmptyRow(String(localized: "No API calls recorded yet."))
            } else {
                ApiUsageSummaryTiles(report: report)
                ApiUsageDailyChart(report: report)
                    .equatable()
                if !report.purposes.isEmpty {
                    ApiUsagePurposeList(purposes: report.purposes)
                }
            }
        } note: {
            Text("Costs are estimated from the built-in price list or each provider's custom prices, and can differ from the provider's bill.")
            if report.month.unpricedCalls > 0 {
                Text("\(report.month.unpricedCalls) calls this month had no price and aren't included.")
            }
        }
    }

    private func providerFallbackCard(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        let values = settings.values
        let active = stringValue("dispatcher.active_provider", values.activeProvider)
        let fallback = stringsValue("dispatcher.fallback_providers", values.fallbackProviders)
        let candidates = settings.providers.map(\.name).filter { $0 != active && !fallback.contains($0) }
        let keyless = Set(settings.providers.filter { !$0.keyConfigured && !$0.isSubscription }.map(\.name))
        let signedOut = Set(settings.providers.filter { !$0.keyConfigured && $0.isSubscription }.map(\.name))
        let marks = Dictionary(settings.providers.map { ($0.name, providerMarkName($0)) }, uniquingKeysWith: { first, _ in first })
        let showFallback = filter.row("providerFallback")
        let showEffort = filter.row("providerEffort")
        let showAgentModel = filter.row("agentModel")
        return SettingsGroup(kind: .providerFallback) {
            if showFallback {
                listRow("providerFallback", filter) {
                    EmptyView()
                } footer: {
                    SettingsOrderedList(
                        items: fallback,
                        candidates: candidates,
                        fallbackSymbol: "cpu",
                        disabledReason: store.offlineReason,
                        markName: { marks[$0] ?? $0 },
                        warning: { name in
                            if keyless.contains(name) {
                                return String(localized: "Missing key, skipped")
                            }
                            return signedOut.contains(name) ? String(localized: "Not signed in, skipped") : nil
                        },
                        onChange: { next in
                            apply(["dispatcher.fallback_providers": jsonArray(next)], row: "providerFallback")
                        }
                    )
                }
            }
            if showEffort {
                if showFallback {
                    K9RowDivider()
                }
                row("providerEffort", filter) {
                    segmented("dispatcher.effort", values.providerEffort, options: SettingsStaticMetadata.effortOptions, row: "providerEffort", in: filter)
                }
            }
            if showAgentModel {
                if showFallback || showEffort {
                    K9RowDivider()
                }
                row("agentModel", filter) {
                    agentModelValue(settings)
                }
            }
        }
    }

    @ViewBuilder
    private func agentModelValue(_ settings: SettingsPayload) -> some View {
        if let model = settings.agentModel, !model.isEmpty {
            Text(K9HarnessMark.modelTitle(for: model))
                .font(.k9(.caption, design: .monospaced))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(model)
        } else if let badge = agentModelBadge(settings) {
            SettingsChipView(chip: badge)
        }
    }

    private func selectProvider(_ name: String, _ settings: SettingsPayload) {
        let activeKey = "dispatcher.active_provider"
        let fallbackKey = "dispatcher.fallback_providers"
        let current = stringValue(activeKey, settings.values.activeProvider)
        guard name != current else { return }
        var changes: [String: JSONValue] = [activeKey: .string(name)]
        let fallback = stringsValue(fallbackKey, settings.values.fallbackProviders)
        if fallback.contains(name) {
            changes[fallbackKey] = jsonArray(swapped(fallback, replacing: name, with: current))
        }
        apply(changes, row: providerRowID(name))
    }

    private func enginesCard(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        let active = stringValue("executor.active_engine", settings.values.activeEngine)
        let effort = stringValue("executor.effort", settings.values.engineEffort)
        let visibleEngines = settings.engines.filter { filter.row(engineRowID($0.name)) }
        let showEmpty = settings.engines.isEmpty && filter.row("enginesEmpty")
        return SettingsGroup(kind: .engines, showsTitle: false) {
            if showEmpty {
                K9EmptyRow(String(localized: "No engines are configured yet."))
            }
            ForEach(Array(visibleEngines.enumerated()), id: \.element.id) { index, engine in
                if index > 0 || showEmpty {
                    K9RowDivider()
                }
                SettingsOptionRow(
                    isSelected: engine.name == active,
                    markName: engineMarkName(engine),
                    fallbackSymbol: "engine.combustion",
                    title: K9HarnessMark.displayTitle(for: engine.name),
                    rawName: rawNameLabel(engine.name),
                    subtitle: SettingsCommandPreview.line(
                        command: engine.command,
                        args: engine.args,
                        promptMode: engine.promptMode,
                        effort: effort
                    ),
                    isSubtitleCode: true,
                    error: rowErrors[engineRowID(engine.name)],
                    disabledReason: store.offlineReason,
                    onSelect: { selectEngine(engine.name, settings) },
                    onEdit: { engineEditor = EngineEditorContext(engine: engine) }
                ) { _ in
                    K9StatusBadge(
                        text: engine.installed ? String(localized: "Installed") : String(localized: "Not Installed"),
                        tone: engine.installed ? .green : .amber
                    )
                    .help(engine.commandPath ?? String(localized: "\(engine.command) wasn't found on the server's PATH."))
                }
            }
        } note: {
            Text("The selected engine is the default. You can choose another one when you add a task.")
        }
    }

    private func engineFallbackCard(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        let values = settings.values
        let active = stringValue("executor.active_engine", values.activeEngine)
        let fallback = stringsValue("executor.fallback_engines", values.fallbackEngines)
        let candidates = settings.engines.map(\.name).filter { $0 != active && !fallback.contains($0) }
        let marks = Dictionary(settings.engines.map { ($0.name, engineMarkName($0)) }, uniquingKeysWith: { first, _ in first })
        let showFallback = filter.row("engineFallback")
        let showEffort = filter.row("engineEffort")
        return SettingsGroup(kind: .engineFallback) {
            if showFallback {
                listRow("engineFallback", filter) {
                    EmptyView()
                } footer: {
                    SettingsOrderedList(
                        items: fallback,
                        candidates: candidates,
                        fallbackSymbol: "engine.combustion",
                        disabledReason: store.offlineReason,
                        markName: { marks[$0] ?? $0 },
                        onChange: { next in
                            apply(["executor.fallback_engines": jsonArray(next)], row: "engineFallback")
                        }
                    )
                }
            }
            if showEffort {
                if showFallback {
                    K9RowDivider()
                }
                row("engineEffort", filter) {
                    segmented("executor.effort", values.engineEffort, options: SettingsStaticMetadata.effortOptions, row: "engineEffort", in: filter)
                }
            }
        }
    }

    private func selectEngine(_ name: String, _ settings: SettingsPayload) {
        let activeKey = "executor.active_engine"
        let fallbackKey = "executor.fallback_engines"
        let current = stringValue(activeKey, settings.values.activeEngine)
        guard name != current else { return }
        var changes: [String: JSONValue] = [activeKey: .string(name)]
        let fallback = stringsValue(fallbackKey, settings.values.fallbackEngines)
        if fallback.contains(name) {
            changes[fallbackKey] = jsonArray(swapped(fallback, replacing: name, with: current))
        }
        apply(changes, row: engineRowID(name))
    }

    private func simulatorPoolCard(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        SettingsSimulatorPoolCardView(
            store: store,
            settings: settings,
            filter: filter,
            poolState: simulatorPoolState,
            simulatorNames: stringsValue("simulators.names", settings.values.simulatorNames),
            simulatorUdids: stringsValue("simulators.udids", settings.values.simulatorUdids),
            rowErrors: rowErrors,
            disabledReason: store.offlineReason,
            onApply: { changes, row, completion in
                apply(changes, row: row, completion: completion)
            },
            onNewSimulator: {
                showsNewSimulator = true
            }
        )
    }

    private func buildCacheCard(_ settings: SettingsPayload, _ filter: SettingsFilter) -> some View {
        let values = settings.values
        let isCacheOn = boolValue("build_cache.enabled", values.buildCacheEnabled)
        let root = stringValue("build_cache.root", values.buildCacheRoot)
        let derived = stringValue("build_cache.device_derived_path", values.deviceDerivedPath)
        let offReason = isCacheOn ? nil : switchReason("cacheEnabled", filter)
        let showEnabled = filter.row("cacheEnabled")
        let showCas = filter.row("cas")
        let showRoot = filter.row("cacheRoot")
        let showDerived = filter.row("deviceDerived")
        return SettingsGroup(kind: .buildCache) {
            if showEnabled {
                row("cacheEnabled", filter) {
                    toggle("build_cache.enabled", values.buildCacheEnabled, row: "cacheEnabled", in: filter)
                }
            }
            if showCas {
                if showEnabled {
                    K9RowDivider()
                }
                row("cas", filter, isDimmed: !isCacheOn, indent: 20) {
                    toggle("build_cache.enable_cas", values.enableCas, row: "cas", in: filter, disabledReason: offReason)
                }
            }
            if showRoot {
                if showEnabled || showCas {
                    K9RowDivider()
                }
                row("cacheRoot", filter, isDimmed: !isCacheOn) {
                    SettingsPathText(text: root)
                    revealButton(root)
                    changeDirectoryButton(
                        key: "build_cache.root",
                        row: "cacheRoot",
                        title: String(localized: "Choose Cache Directory"),
                        message: String(localized: "The shared DerivedData and compilation cache are stored in this directory."),
                        current: root,
                        disabledReason: offReason
                    )
                }
            }
            if showDerived {
                if showEnabled || showCas || showRoot {
                    K9RowDivider()
                }
                row("deviceDerived", filter, isDimmed: !isCacheOn) {
                    if derived.isEmpty {
                        Text("Default")
                            .font(.k9(.caption))
                            .foregroundStyle(K9TextColor.secondary)
                    } else {
                        SettingsPathText(text: derived)
                    }
                    changeDirectoryButton(
                        key: "build_cache.device_derived_path",
                        row: "deviceDerived",
                        title: String(localized: "Choose Device Build Directory"),
                        message: String(localized: "DerivedData for device installs is stored in this directory."),
                        current: derived.isEmpty ? root + "/derived-device" : derived,
                        disabledReason: offReason
                    )
                    if !derived.isEmpty {
                        SettingsActionButton(
                            title: String(localized: "Restore Default"),
                            isEnabled: canWrite && isCacheOn,
                            disabledReason: store.offlineReason ?? offReason
                        ) {
                            apply(["build_cache.device_derived_path": .string("")], row: "deviceDerived")
                        }
                    }
                }
            }
        }
    }

    private func refreshTerminalFontState(forceRefresh: Bool) async {
        async let familiesTask = K9TerminalAppearance.loadMonospaceFontFamilies(forceRefresh: forceRefresh)
        async let defaultsTask = K9TerminalAppearance.loadRexDefaults()
        async let preloadThemes: Void = K9TerminalThemes.preloadCatalog()
        let (families, defaults, _) = await (familiesTask, defaultsTask, preloadThemes)
        guard !Task.isCancelled else { return }
        if terminalFontState.families != families {
            terminalFontState.families = families
        }
        if terminalFontState.rexDefaults != defaults {
            terminalFontState.rexDefaults = defaults
        }
    }

    private func acknowledgementsCard(_ filter: SettingsFilter) -> some View {
        let showNotices = filter.row("thirdPartyNotices")
        let showSource = filter.row("sourceCode")
        return SettingsGroup(kind: .acknowledgements) {
            if showNotices {
                row("thirdPartyNotices", filter) {
                    SettingsActionButton(
                        title: String(localized: "Show Notices"),
                        symbolName: "arrow.up.forward.app",
                        isQuiet: true,
                        isEnabled: SettingsStaticMetadata.noticesURL != nil,
                        disabledReason: SettingsStaticMetadata.thirdPartyNoticesDetail
                    ) {
                        K9Acknowledgements.openNotices()
                    }
                    .padding(.trailing, -K9QuietButtonStyle.inset)
                }
            }
            if showSource {
                if showNotices {
                    K9RowDivider()
                }
                row("sourceCode", filter) {
                    SettingsActionButton(
                        title: String(localized: "Open on GitHub"),
                        symbolName: "arrow.up.right.square",
                        isQuiet: true
                    ) {
                        K9Acknowledgements.openRepository()
                    }
                    .padding(.trailing, -K9QuietButtonStyle.inset)
                }
            }
        }
    }

    private func searchEntries(_ settings: SettingsPayload?, terminalTerms: [String]) -> [SettingsSearchEntry] {
        let projectAware = settings?.projects != nil
        var entries: [SettingsSearchEntry] = []

        func add(_ id: String, _ card: SettingsCardKind, _ title: String, _ detail: String?, _ terms: [String] = []) {
            entries.append(SettingsSearchEntry(
                id: id,
                card: card,
                section: projectAware && card.section == .repository ? .projects : card.section,
                title: title,
                detail: detail,
                terms: terms
            ))
        }

        let fontFamilyTerm = terminalTerms.count > 0 ? [terminalTerms[0]] : []
        let lightThemeTerm = terminalTerms.count > 1 ? [terminalTerms[1]] : []
        let darkThemeTerm = terminalTerms.count > 2 ? [terminalTerms[2]] : []

        add(
            "server", .server, String(localized: "K9 Server"),
            String(localized: "K9 starts the server automatically when it opens."),
            ["server", "pid", "running", "stopped", "connected", String(localized: "Restart K9 Server"), String(localized: "Stop K9 Server"), String(localized: "Start K9 Server")]
        )
        add(
            "setupGuide", .server, String(localized: "Setup Guide"),
            String(localized: "Walks you through checking this Mac, connecting a model and adding a repository."),
            ["setup", "onboarding", "welcome", "doctor", String(localized: "Check This Mac"), String(localized: "Connect a Model"), String(localized: "Add a Repository")]
        )
        add(
            "interfaceLanguage", .language, String(localized: "Interface Language"),
            String(localized: "Language for K9's menus, labels and settings. Takes effect after K9 restarts."),
            ["language", "locale", "AppleLanguages", "English", "简体中文", String(localized: "Follow System"), String(localized: "Restart Now")]
        )
        add(
            "textSize", .language, String(localized: "Text Size"),
            String(localized: "Size of text across K9. ⌘+ and ⌘− in the View menu change it too."),
            ["font", "font-size", "zoom", "scale", "text", "字体", "字号", String(localized: "Make Text Bigger"), String(localized: "Make Text Smaller")]
        )
        add(
            "terminalFontFamily", .terminalFont, String(localized: "Font"),
            String(localized: "Monospaced fonts installed on this Mac."),
            ["font-family", "monospace", "k9.terminal.appearance", String(localized: "Match Rex.app")] + fontFamilyTerm
        )
        add(
            "terminalFontSize", .terminalFont, String(localized: "Font Size"),
            String(localized: "The zoom buttons in Live Rex change it too."),
            ["font-size", "zoom"]
        )
        add(
            "terminalLineHeight", .terminalFont, String(localized: "Line Height"),
            String(localized: "Relative to the font's normal line height."),
            ["adjust-cell-height", "line-height", "line spacing"]
        )
        add(
            "terminalThicken", .terminalFont, String(localized: "Thicken Strokes"),
            String(localized: "Draws text with slightly heavier strokes."),
            ["font-thicken", "bold", "smoothing"]
        )
        add(
            "terminalCursorStyle", .terminalCursor, String(localized: "Cursor Style"),
            String(localized: "Programs running in the terminal can still change it."),
            ["cursor-style"] + K9TerminalCursorStyle.allCases.map(\.settingsTitle)
        )
        add(
            "terminalCursorBlink", .terminalCursor, String(localized: "Blinking Cursor"),
            nil,
            ["cursor-style-blink", "blink"]
        )
        add(
            "terminalColorSource", .terminalColors, String(localized: "Colors"),
            nil,
            ["theme", "palette", "rex"] + K9TerminalColorSource.allCases.map(\.settingsTitle)
        )
        add(
            "terminalLightTheme", .terminalColors, String(localized: "Light Mode Theme"),
            nil,
            ["theme", "palette", "light"] + lightThemeTerm
        )
        add(
            "terminalDarkTheme", .terminalColors, String(localized: "Dark Mode Theme"),
            nil,
            ["theme", "palette", "dark"] + darkThemeTerm
        )
        add(
            "terminalPaddingX", .terminalPadding, String(localized: "Horizontal"),
            String(localized: "Space to the left and right of the text."),
            ["window-padding-x", "padding"]
        )
        add(
            "terminalPaddingY", .terminalPadding, String(localized: "Vertical"),
            String(localized: "Space above and below the text."),
            ["window-padding-y", "padding"]
        )
        add(
            "appVersion", .updates, String(localized: "Version"),
            SettingsStaticMetadata.appVersionDetail,
            ["version", "build", "update", "sparkle", String(localized: "Check Now"), String(localized: "Check for Updates…")]
        )
        add(
            "automaticUpdates", .updates, String(localized: "Check for Updates Automatically"),
            String(localized: "Looks for a new version once a day and asks before installing it."),
            ["update", "automatic", "sparkle"]
        )
        add(
            "commandLineTool", .commandLineTool, String(localized: "k9 Command"),
            nil,
            ["cli", "terminal", "PATH", K9CommandLineTool.linkPath, String(localized: "Install Command Line Tool…")]
        )
        add(
            "thirdPartyNotices", .acknowledgements, String(localized: "Third-Party Notices"),
            SettingsStaticMetadata.thirdPartyNoticesDetail,
            ["license", "licenses", "notices", "credits", "acknowledgements", "open source", "LGPL", "Ghostty", "Sparkle", "Bun", String(localized: "Show Notices")]
        )
        add(
            "sourceCode", .acknowledgements, String(localized: "Source Code"),
            String(localized: "K9 is open source under the MIT License."),
            ["github", "source", "repository", "license", "MIT", K9Acknowledgements.repositoryURL.absoluteString]
        )

        guard let settings else { return entries }
        let values = settings.values
        let autonomy = values.autonomy

        add(
            "polling", .sync, String(localized: "GitHub Polling"),
            nil,
            ["paused", "pause", "poll", "sync", "github", String(localized: "Pause Polling"), String(localized: "Resume Polling")]
        )
        add(
            "autoPoll", .sync, String(localized: "Sync PRs and Issues from GitHub"),
            String(localized: "When off, K9 stops discovering new PRs and issues, and stops syncing CI, conflicts and new commits for existing PRs. Auto CI fixes, review triage and wake-ups for held tasks stop too. CI fix loops in progress and auto-merge are not affected."),
            ["auto_poll_github"]
        )
        add(
            "pollInterval", .sync, String(localized: "Poll Interval"),
            String(localized: "How often K9 syncs GitHub and dispatches queued tasks. Minimum 15 seconds. Takes effect after the server restarts."),
            ["poll_interval_seconds"]
        )
        add(
            "maxConcurrency", .scheduling, String(localized: "Max Concurrency"),
            String(localized: "The maximum number of tasks running at once. Tasks waiting for input also take a slot."),
            ["max_concurrency"]
        )
        add(
            "simulatorLimit", .scheduling, String(localized: "Max Simulators in Use"),
            String(localized: "The maximum number of simulators tasks hold at once, iPads included. At the limit, tasks that need a simulator wait and other tasks still start. Ad-hoc tasks start right away and can go over it."),
            ["simulators.max_in_use"]
        )
        add(
            "stallTimeout", .scheduling, String(localized: "Stall Timeout"),
            String(localized: "A running task with no activity for this long is retried automatically. From the 2nd retry it switches to the fallback engine, and after 3 retries it's marked stalled."),
            ["stall_timeout_minutes"]
        )
        add(
            "tabClose", .scheduling, String(localized: "Close Finished Tabs"),
            String(localized: "After a task finishes, its agent's Rex tab closes once nothing in it has changed for this long. Opening the task in Rex later picks up the agent's conversation again, or starts a new one if it is gone."),
            ["finished_tab_close_minutes", "rex", "resume"]
        )
        if values.memoryEnabled != nil {
            add(
                "agentMemory", .memory, String(localized: "Learn From Runs and Your Messages"),
                String(localized: "K9 keeps short notes for each project, such as what works when a command fails or a preference you stated, and gives them to later agent runs. When off, it learns nothing new and runs get no notes. Existing notes are kept. When you turn it on again, K9 also reads what happened in between, up to seven days back."),
                ["memory.enabled", "k9 memory", "notes", "learn"]
            )
        }
        if values.k9AgentShell != nil {
            add(
                "agentShell", .agentShell, String(localized: "Run Commands on This Mac"),
                String(localized: "The K9 Agent runs shell commands with your permissions, right away and without asking first: it can read and change files, run scripts and a skill's steps, and use git and gh. When off, it works only through K9's own tools and hands commands to a coding agent."),
                ["k9_agent.shell", "shell", "terminal", "bash", "command"]
            )
        }
        if values.memoryDailyLimitUsd != nil {
            add(
                "memoryLimit", .memory, String(localized: "Daily Spending Limit"),
                String(localized: "Learning stops once it has cost this much in a day, and goes on the next day. A call without a known price, such as one through a ChatGPT sign-in, counts as $0.10."),
                ["memory.daily_limit_usd", "k9 memory", "budget", "cost"]
            )
        }
        add(
            "reportLanguage", .language, String(localized: "Report Language"),
            String(localized: "Language for task summaries, decision cards and K9 Agent replies. Comments, replies, PR titles and descriptions that agents write for GitHub are in English."),
            ["report_language", "简体中文", "English"]
        )
        add(
            "githubLanguage", .language, String(localized: "GitHub Language"),
            String(localized: "Comments you write in K9 are translated into this language, and you check them before they're posted."),
            ["github_language", "GitHub", "comment", "translate"] + K9GitHubLanguage.options.map(\.title)
        )
        add(
            "notifications", .language, String(localized: "System Notifications"),
            String(localized: "Show a macOS notification when a task finishes, fails, stalls or needs your decision, when a PR merges, or when a CI fix makes progress."),
            ["notifications.macos_popup"]
        )

        var projectTerms = ["projects", "PROJECT.md"]
        for project in settings.projects ?? [] {
            projectTerms += [project.id, project.name]
            for repo in project.repos {
                projectTerms += [repo.key, repo.repo, repo.repoPath]
            }
        }
        add("projects", .projects, String(localized: "Projects"), nil, projectTerms)
        if !projectAware {
            add(
                "repo", .location, String(localized: "GitHub Repository"),
                String(localized: "PRs, issues and comments all go to this repository. Task records aren't separated by repository, so use a new K9 data directory to switch repositories."),
                ["repo", values.repo]
            )
        }
        add(
            "githubLogin", projectAware ? .myPRs : .location, String(localized: "GitHub Login"),
            String(localized: "K9 uses the gh command-line login on this Mac. It can't be changed here."),
            ["gh", settings.githubLogin ?? ""]
        )
        if !projectAware {
            add(
                "repoPath", .location, String(localized: "Local Clone"),
                String(localized: "The repository directory used to fetch code and create worktrees."),
                ["repo_path", stringValue("repo_path", values.repoPath)]
            )
            add(
                "worktreeRoot", .location, String(localized: "Worktree Directory"),
                String(localized: "New worktrees are created here. Worktrees in the old directory aren't cleaned up automatically."),
                ["worktree_root", stringValue("worktree_root", values.worktreeRoot)]
            )
        }
        add(
            "selfAuthors", .myPRs, String(localized: "My GitHub Accounts"),
            String(localized: "PRs opened by these accounts follow the rule below, and local tasks are recorded under the first account."),
            ["pr_policy.self_authors"] + stringsValue("pr_policy.self_authors", values.selfAuthors)
        )
        add(
            "selfPrMode", .myPRs, String(localized: "My Own PRs"),
            selfPrModeDescription(stringValue("pr_policy.self_pr_mode", values.selfPrMode)),
            ["pr_policy.self_pr_mode", String(localized: "Tracking Only"), String(localized: "Ignore"), String(localized: "Handle Normally")]
        )

        add(
            "defaultLevel", .level, String(localized: "Default Autonomy Level"),
            levelDescription(stringValue("autonomy.default_level", autonomy.defaultLevel.rawValue)),
            ["autonomy.default_level"] + AutonomyLevel.allCases.map(\.displayLabel)
        )
        add(
            "autoFixCI", .advance, String(localized: "Auto-Fix CI & Merge Conflicts"),
            String(localized: "When a PR's CI fails, K9 queues a fix automatically, up to 5 times. It resolves merge conflicts when you ask, or on its own for a PR with auto-merge turned on."),
            ["autonomy.auto_fix_ci_and_conflicts"]
        )
        add(
            "autoTriage", .advance, String(localized: "Auto-Triage Review Threads"),
            String(localized: "When a PR is stuck on unresolved review comments, K9 dispatches an agent to work through them. Fixes that should be made are committed locally, and the rest get a reason to dismiss or are left for you to decide."),
            ["autonomy.auto_triage_review_threads"]
        )
        add(
            "publishReplies", .advance, String(localized: "Publish Review Replies Directly"),
            String(localized: "When on, K9 pushes the fixes from triage and replies to fixed comments and bot comments. When off, they're only recorded in the decision log."),
            ["draft_only"]
        )
        add(
            "autoAdvance", .advance, String(localized: "Auto-Advance Reproduced Issues"),
            String(localized: "When a bug is reproduced and has no verified fix yet, K9 starts implementing it automatically."),
            ["autonomy.auto_advance_reproduced_issue"]
        )
        add(
            "commentFollowup", .advance, String(localized: "Follow Up on New Comments"),
            String(localized: "When someone else comments on an issue or pull request that is waiting for you, K9 picks it up: an evaluated feature request is re-assessed with the comment, an issue waiting for more information is triaged again, and a reviewed pull request is re-checked without changing code. An evaluated feature request is also re-assessed when someone else links a new pull request to its issue."),
            ["autonomy.auto_followup_new_comments"]
        )
        add(
            "verifyAfterQA", .gates, String(localized: "Auto-Verify After QA"),
            String(localized: "After QA or a fix finishes, K9 dispatches an independent verification. It skips docs-only changes and, in iOS repositories, changes that touch no app code."),
            ["autonomy.auto_verify_after_qa"]
        )
        add(
            "interrogate", .gates, String(localized: "Auto-Review High Risk"),
            String(localized: "When the agent rates a change high risk, K9 dispatches an adversarial review automatically."),
            ["autonomy.auto_interrogate_high_risk"]
        )
        add(
            "commentGate", .gates, String(localized: "Comment Hygiene Gate"),
            String(localized: "Flags code comments, TODO markers and lint or type suppressions that a change adds, and tells agents to write none. Applies at every level. When off, agents follow the comment style of the surrounding code."),
            ["autonomy.comment_gate"]
        )
        add(
            "fixGate", .gates, String(localized: "Auto-Fix Quality Gate Findings"),
            String(localized: "When independent verification fails, the adversarial review has findings, or comments need cleanup, K9 dispatches a fix automatically, up to two rounds."),
            ["autonomy.auto_fix_gate_findings"]
        )
        add(
            "ship", .gates, String(localized: "Auto-Ship After Gates"),
            String(localized: "After all gates pass, K9 pushes the fix commits automatically, or opens a PR for an issue fix."),
            ["autonomy.auto_ship_after_gates"]
        )
        add(
            "requireVerifier", .verification, String(localized: "Require Independent Verification Before Merge"),
            String(localized: "A passing independent verification that covers the latest commit is required before merging."),
            ["autonomy.require_independent_verifier"]
        )
        add(
            "verifierHarness", .verification, String(localized: "Verifier Engine"),
            String(localized: "The engine used for independent verification. If it wrote the change being verified, K9 switches to another one."),
            ["autonomy.verifier_harness"] + settings.engines.map(\.name)
        )
        add(
            "restack", .afterMerge, String(localized: "Auto-Restack Child PRs"),
            String(localized: "After K9 merges a parent PR, it rebases the child PRs built on it onto the parent's target branch."),
            ["autonomy.auto_restack_children"]
        )
        add(
            "updateBranch", .afterMerge, String(localized: "Auto-Update Behind PR Branches"),
            String(localized: "When a PR that K9 auto-merges falls behind its target branch, K9 first updates the PR branch on GitHub and merges after CI passes. It updates up to 5 times, and cancels auto-merge if the PR is still behind."),
            ["auto_merge.update_branch", String(localized: "Always On")]
        )

        for subscription in settings.subscriptions {
            add(
                SettingsSubscriptionsCard.rowID(subscription.id), .subscriptions, subscription.localizedLabel,
                subscription.localizedPlan,
                ["subscription", "sign in", "login", "oauth", "auth.json", subscription.id, subscription.label, subscription.providerType, subscription.account ?? ""] + subscription.channels
            )
        }
        if settings.providers.isEmpty {
            add(
                "providersEmpty", .providers, SettingsCardKind.providers.title, nil,
                ["dispatcher.providers", "dispatcher.active_provider"]
            )
        }
        for provider in settings.providers {
            add(
                providerRowID(provider.name), .providers, K9HarnessMark.displayTitle(for: provider.name),
                "\(SettingsProvider.typeLabel(provider.type)) · \(provider.model)",
                ["dispatcher.providers.\(provider.name)", "dispatcher.active_provider", provider.name, provider.type, provider.apiKeyEnv, provider.baseUrl ?? ""]
            )
        }
        if let report = settings.apiUsage {
            var usageTerms = ["usage", "cost", "spend", "budget", "billing", "price", "token", "api_usage"]
            usageTerms.append(String(localized: "API Usage"))
            usageTerms.append(String(localized: "Monthly Budget (USD)"))
            usageTerms.append(String(localized: "This Month"))
            usageTerms.append(String(localized: "Last 30 Days"))
            usageTerms.append(contentsOf: report.channels.map(\.provider))
            add(
                "providerUsage", .providerUsage, SettingsCardKind.providerUsage.title,
                String(localized: "Costs are estimated from the built-in price list or each provider's custom prices, and can differ from the provider's bill."),
                usageTerms
            )
        }
        let providerFallback = stringsValue("dispatcher.fallback_providers", values.fallbackProviders)
        add(
            "providerFallback", .providerFallback, String(localized: "Fallback Order"),
            String(localized: "When the active provider fails or has no key, K9 tries these in order. Drag to reorder."),
            ["dispatcher.fallback_providers"] + providerFallback + providerFallback.map { K9HarnessMark.displayTitle(for: $0) }
        )
        add(
            "providerEffort", .providerFallback, String(localized: "Reasoning Effort"),
            String(localized: "Reasoning effort for API calls and the K9 Agent. Gemini treats Extra High and Max as High."),
            ["dispatcher.effort"] + SettingsStaticMetadata.effortLevels + SettingsStaticMetadata.effortOptions.map(\.title)
        )
        add(
            "agentModel", .providerFallback, String(localized: "K9 Agent Model"),
            String(localized: "Uses the first Anthropic or Gemini provider with a configured key, or a ChatGPT sign-in, checking the active provider and then the fallback order."),
            ["workbench.model", settings.agentModel ?? ""]
        )

        if let skills = settings.skills {
            let skillTerms = ["skills", "skills.disabled", "SKILL.md"]
            if skills.isEmpty {
                add("skillsEmpty", .skills, SettingsCardKind.skills.title, nil, skillTerms)
            }
            for skill in skills {
                add(
                    SettingsSkillsCardView.rowID(skill.name), .skills, skill.name,
                    skill.description,
                    skillTerms + [skill.location]
                )
            }
        }

        let engineEffort = stringValue("executor.effort", values.engineEffort)
        if settings.engines.isEmpty {
            add(
                "enginesEmpty", .engines, SettingsCardKind.engines.title, nil,
                ["executor.engines", "executor.active_engine"]
            )
        }
        for engine in settings.engines {
            add(
                engineRowID(engine.name), .engines, K9HarnessMark.displayTitle(for: engine.name),
                SettingsCommandPreview.line(command: engine.command, args: engine.args, promptMode: engine.promptMode, effort: engineEffort),
                ["executor.engines.\(engine.name)", "executor.active_engine", engine.name, engine.command]
            )
        }
        let engineFallback = stringsValue("executor.fallback_engines", values.fallbackEngines)
        add(
            "engineFallback", .engineFallback, String(localized: "Fallback Order"),
            String(localized: "When the default engine's command can't be found, K9 looks for an available one in this order. From a task's 2nd stall retry, or when a transient API error can't resume in place, K9 switches to the first engine in this order that differs from the current one. Verification and review runs don't switch."),
            ["executor.fallback_engines"] + engineFallback + engineFallback.map { K9HarnessMark.displayTitle(for: $0) }
        )
        add(
            "engineEffort", .engineFallback, String(localized: "Reasoning Effort"),
            String(localized: "Passed to the engine command as `--effort`. Not overridden when the engine arguments already include `--effort`."),
            ["executor.effort"] + SettingsStaticMetadata.effortLevels + SettingsStaticMetadata.effortOptions.map(\.title)
        )

        if settings.simulators.isEmpty {
            add(
                "simulatorsEmpty", .simulatorPool, String(localized: "Simulator Pool"), nil,
                ["simulators", "simulators.names", "simulators.udids"]
            )
        }
        for simulator in settings.simulators {
            add(
                simulatorRowID(simulator), .simulatorPool, simulator.name,
                "\(simulator.model) · \(K9Formatter.simulatorRuntime(simulator.runtime))",
                ["simulators", "simulators.names", "simulators.udids", simulator.udid, simulator.leasedTaskId ?? ""]
            )
        }
        add(
            "cacheEnabled", .buildCache, String(localized: "Shared Build Cache"),
            String(localized: "Tasks on the same simulator share DerivedData, so incremental builds are faster. When off, each worktree builds on its own."),
            ["build_cache.enabled", "DerivedData"]
        )
        add(
            "cas", .buildCache, String(localized: "Xcode Compilation Cache (CAS)"),
            String(localized: "Turns on the Xcode compilation cache inside the shared cache. Applies to simulator builds only."),
            ["build_cache.enable_cas"]
        )
        add(
            "cacheRoot", .buildCache, String(localized: "Cache Directory"),
            String(localized: "Where the shared DerivedData and compilation cache are stored."),
            ["build_cache.root", stringValue("build_cache.root", values.buildCacheRoot)]
        )
        add(
            "deviceDerived", .buildCache, String(localized: "Device Build Directory"),
            String(localized: "DerivedData used when installing on a device. Defaults to derived-device inside the cache directory."),
            ["build_cache.device_derived_path", stringValue("build_cache.device_derived_path", values.deviceDerivedPath)]
        )
        add(
            "dataDirectory", .dataLocation, String(localized: "K9 Data Directory"),
            String(localized: "Config, database and run records are all stored here, set by the `K9_HOME` environment variable."),
            ["K9_HOME", SettingsPath.collapsed(settings.k9Home)]
        )

        return entries
    }

    private func boolValue(_ key: String, _ base: Bool) -> Bool {
        pending[key]?.boolValue ?? base
    }

    private func stringValue(_ key: String, _ base: String) -> String {
        pending[key]?.stringValue ?? base
    }

    private func intValue(_ key: String, _ base: Int) -> Int {
        pending[key]?.intValue ?? base
    }

    private func stringsValue(_ key: String, _ base: [String]) -> [String] {
        guard let array = pending[key]?.arrayValue else { return base }
        return array.compactMap(\.stringValue)
    }

    private func jsonArray(_ values: [String]) -> JSONValue {
        .array(values.map { JSONValue.string($0) })
    }

    private func apply(_ changes: [String: JSONValue], row: String, completion: ((Bool) -> Void)? = nil) {
        guard canWrite, !changes.isEmpty else { return }
        for (key, value) in changes {
            pending[key] = value
        }
        rowErrors[row] = nil
        Task {
            let ok = await store.applySettings(changes)
            for (key, value) in changes where pending[key] == value {
                pending[key] = nil
            }
            if !ok {
                rowErrors[row] = settingsConsumeError(store, fallback: String(localized: "Couldn't save this setting."))
            }
            completion?(ok)
        }
    }

    private func swapped(_ list: [String], replacing name: String, with replacement: String) -> [String] {
        var result: [String] = []
        for item in list {
            let next = item == name ? replacement : item
            if !next.isEmpty, !result.contains(next) {
                result.append(next)
            }
        }
        return result
    }

    private func providerRowID(_ name: String) -> String {
        "provider:\(name)"
    }

    private func engineRowID(_ name: String) -> String {
        "engine:\(name)"
    }

    private func simulatorRowID(_ simulator: SettingsSimulator) -> String {
        "simulator:\(simulator.udid)"
    }

    private func providerMarkName(_ provider: SettingsProvider) -> String {
        K9HarnessMark.artwork(for: provider.name) != nil ? provider.name : provider.type
    }

    private func engineMarkName(_ engine: SettingsEngine) -> String {
        K9HarnessMark.artwork(for: engine.name) != nil ? engine.name : engine.command
    }

    private func rawNameLabel(_ name: String) -> String? {
        K9HarnessMark.displayTitle(for: name).lowercased() == name.lowercased() ? nil : name
    }

    private func switchReason(_ id: String, _ filter: SettingsFilter) -> String {
        String(localized: "Turn on “\(filter.title(id))” to change this.")
    }

    private func row<Control: View>(
        _ id: String,
        _ filter: SettingsFilter,
        detail: String? = nil,
        chips: [SettingsChip] = [],
        error: String? = nil,
        isDimmed: Bool = false,
        indent: CGFloat = 0,
        showsTitle: Bool = true,
        @ViewBuilder control: () -> Control
    ) -> SettingsRow<Control, EmptyView> {
        SettingsRow(
            title: filter.title(id),
            detail: detail ?? filter.detail(id),
            chips: chips,
            error: error ?? rowErrors[id],
            isDimmed: isDimmed,
            indent: indent,
            showsTitle: showsTitle,
            control: control
        )
    }

    private func listRow<Control: View, Footer: View>(
        _ id: String,
        _ filter: SettingsFilter,
        @ViewBuilder control: () -> Control,
        @ViewBuilder footer: () -> Footer
    ) -> SettingsRow<Control, Footer> {
        SettingsRow(
            title: filter.title(id),
            detail: filter.detail(id),
            error: rowErrors[id],
            control: control,
            footer: footer
        )
    }

    private func toggle(
        _ key: String,
        _ base: Bool,
        row: String,
        in filter: SettingsFilter,
        disabledReason: String? = nil,
        inverted: Bool = false
    ) -> some View {
        Toggle(filter.title(row), isOn: Binding(
            get: { inverted ? !boolValue(key, base) : boolValue(key, base) },
            set: { newValue in
                apply([key: .bool(inverted ? !newValue : newValue)], row: row)
            }
        ))
        .labelsHidden()
        .toggleStyle(SettingsSwitchToggleStyle())
        .k9Disabled(store.offlineReason ?? disabledReason)
    }

    private func segmented(_ key: String, _ base: String, options: [SettingsOption], row: String, in filter: SettingsFilter) -> some View {
        K9SegmentedPicker(filter.title(row), selection: Binding(
            get: { stringValue(key, base) },
            set: { newValue in
                apply([key: .string(newValue)], row: row)
            }
        )) {
            ForEach(options) { option in
                if let symbolName = option.symbolName {
                    Label(option.title, systemImage: symbolName)
                        .tag(option.value)
                } else {
                    Text(option.title)
                        .tag(option.value)
                }
            }
        }
        .controlSize(.small)
        .k9Disabled(store.offlineReason)
    }

    private func revealButton(_ path: String) -> some View {
        SettingsActionButton(title: String(localized: "Reveal in Finder"), symbolName: "folder", isQuiet: true) {
            store.revealPathInFinder(SettingsPath.expanded(path))
        }
    }

    private func changeDirectoryButton(
        key: String,
        row: String,
        title: String,
        message: String,
        current: String,
        disabledReason: String? = nil
    ) -> some View {
        SettingsActionButton(
            title: String(localized: "Change Directory…"),
            isEnabled: canWrite && disabledReason == nil,
            disabledReason: store.offlineReason ?? disabledReason
        ) {
            guard let chosen = store.chooseDirectory(title: title, message: message, current: SettingsPath.expanded(current)) else {
                return
            }
            let gitPath = (SettingsPath.expanded(chosen) as NSString).appendingPathComponent(".git")
            if key == "repo_path", !FileManager.default.fileExists(atPath: gitPath) {
                rowErrors[row] = String(localized: "\(chosen) isn't a Git repository.")
                return
            }
            if chosen != current {
                apply([key: .string(chosen)], row: row)
            }
        }
    }
}

struct SettingsContentItem: Identifiable {
    struct ID: Hashable {
        let section: SettingsSection
        let card: SettingsCardKind?
    }

    let section: SettingsSection
    let card: SettingsCardKind?
    let endsSection: Bool

    var id: ID {
        ID(section: section, card: card)
    }
}

enum SettingsSlotID: Hashable {
    case banner
    case item(SettingsContentItem.ID)
    case emptySearch

    var card: SettingsCardKind? {
        guard case .item(let item) = self else { return nil }
        return item.card
    }
}

struct SettingsSlotEntry: Equatable {
    let id: SettingsSlotID
    let section: SettingsSection?
    let isHeader: Bool
    let estimatedHeight: CGFloat
}

@MainActor
private enum SettingsRefreshClock {
    static var lastLoadedAt: Date?
}

private struct SettingsContentKey: Equatable {
    let settings: SettingsPayload?
    let connectionState: K9ConnectionState
    let isLoadingSettings: Bool
    let settingsLoadError: String?
    let query: String
    let pending: [String: JSONValue]
    let rowErrors: [String: String]
    let interfaceLanguage: K9InterfaceLanguage
    let systemLocalization: String
    let visibleSections: [SettingsSection]
    let entries: [SettingsSlotEntry]
}

private struct SettingsRenderFingerprint: Equatable {
    let contentKey: SettingsContentKey
    let colorScheme: ColorScheme
    let reduceMotion: Bool
    let locale: Locale
}

@MainActor
@Observable
final class SettingsScrollSpy {
    nonisolated static let threshold: CGFloat = 120

    var activeSection: SettingsSection? = .general
    private(set) var isScrolled = false
    @ObservationIgnored private var heldSection: SettingsSection?
    @ObservationIgnored private var sectionOffsets: [SettingsSection: CGFloat] = [:]
    @ObservationIgnored private var visibleSections: [SettingsSection] = []
    @ObservationIgnored private var lastScrollOffset: CGFloat = 0
    @ObservationIgnored private var lastAtBottom: Bool = false

    func updateLayout(sectionOffsets: [SettingsSection: CGFloat], visible: [SettingsSection]) {
        self.sectionOffsets = sectionOffsets
        self.visibleSections = visible
        refresh()
    }

    func handleScroll(offsetY: CGFloat, viewportHeight: CGFloat, contentHeight: CGFloat) {
        lastScrollOffset = offsetY
        if isScrolled != (offsetY > 1) {
            isScrolled = offsetY > 1
        }
        lastAtBottom = offsetY > 1 && offsetY + viewportHeight >= contentHeight - 4
        refresh()
    }

    func hold(_ section: SettingsSection?) {
        guard heldSection != section else { return }
        heldSection = section
        refresh()
    }

    private func refresh() {
        var current = visibleSections.first
        let cutoff = lastScrollOffset + Self.threshold
        for section in visibleSections {
            if let minY = sectionOffsets[section], minY <= cutoff {
                current = section
            }
        }
        if lastAtBottom, let last = visibleSections.last {
            current = last
        }
        if let heldSection, visibleSections.contains(heldSection) {
            current = heldSection
        }
        if activeSection != current {
            activeSection = current
        }
    }
}

private struct SettingsTopFade: View {
    let spy: SettingsScrollSpy

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        K9EdgeFade(color: K9Surface.panelBackground(colorScheme))
            .opacity(spy.isScrolled ? 1 : 0)
            .animation(K9Motion.hoverEase, value: spy.isScrolled)
    }
}

private final class SettingsNSScrollView: NSScrollView {
    var onActiveScrollChanged: ((Bool) -> Void)?
    private(set) var isActivelyScrolling = false
    private var endScrollWorkItem: DispatchWorkItem?
    private var isInLiveScroll = false

    override var isOpaque: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWillStartLiveScroll(_:)),
            name: NSScrollView.willStartLiveScrollNotification,
            object: self
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDidEndLiveScroll(_:)),
            name: NSScrollView.didEndLiveScrollNotification,
            object: self
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        endScrollWorkItem?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    override func scrollWheel(with event: NSEvent) {
        markScrollingActive()
        super.scrollWheel(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        endScrollingImmediately()
        super.mouseDown(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        endScrollingImmediately()
        super.rightMouseDown(with: event)
    }

    override func otherMouseDown(with event: NSEvent) {
        endScrollingImmediately()
        super.otherMouseDown(with: event)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = superview.map { convert(point, from: $0) } ?? point
        guard bounds.contains(localPoint) else { return nil }
        if isActivelyScrolling {
            if let eventType = NSApp.currentEvent?.type,
               eventType == .leftMouseDown || eventType == .rightMouseDown || eventType == .otherMouseDown {
                endScrollingImmediately()
                return super.hitTest(point)
            }
            if let scroller = verticalScroller, !scroller.isHidden, scroller.frame.contains(localPoint) {
                return super.hitTest(point)
            }
            return self
        }
        return super.hitTest(point)
    }

    private func markScrollingActive() {
        endScrollWorkItem?.cancel()
        if !isActivelyScrolling {
            isActivelyScrolling = true
            onActiveScrollChanged?(true)
        }
        scheduleEndScroll()
    }

    private func scheduleEndScroll() {
        endScrollWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isInLiveScroll else { return }
            self.finishScrolling()
        }
        endScrollWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: item)
    }

    func endScrollingImmediately() {
        endScrollWorkItem?.cancel()
        endScrollWorkItem = nil
        isInLiveScroll = false
        finishScrolling()
    }

    private func finishScrolling() {
        guard isActivelyScrolling else { return }
        isActivelyScrolling = false
        onActiveScrollChanged?(false)
    }

    @objc private func handleWillStartLiveScroll(_ notification: Notification) {
        isInLiveScroll = true
        markScrollingActive()
    }

    @objc private func handleDidEndLiveScroll(_ notification: Notification) {
        isInLiveScroll = false
        scheduleEndScroll()
    }
}

private final class FlippedClipView: NSClipView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
}

private final class FlippedDocumentView: NSView {
    var fillColor: NSColor = .windowBackgroundColor {
        didSet {
            if oldValue != fillColor {
                needsDisplay = true
            }
        }
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = fillColor.cgColor
    }
}

private struct SettingsCardHostContainer: View {
    let width: CGFloat
    let content: AnyView
    let onHeightChange: (CGFloat) -> Void

    var body: some View {
        content
            .frame(width: max(width, 1), alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { geometry in
                geometry.size.height
            } action: { height in
                onHeightChange(height)
            }
    }
}

private final class SettingsCardHostingView: NSHostingView<SettingsCardHostContainer> {
    weak var scrollView: SettingsNSScrollView?
    private var needsTrackingAreaFlush = false
    private var needsCursorRectFlush = false

    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        if scrollView?.isActivelyScrolling == true {
            needsTrackingAreaFlush = true
            return
        }
        needsTrackingAreaFlush = false
        super.updateTrackingAreas()
    }

    override func resetCursorRects() {
        if scrollView?.isActivelyScrolling == true {
            needsCursorRectFlush = true
            return
        }
        needsCursorRectFlush = false
        super.resetCursorRects()
    }

    func flushDeferredTrackingIfNeeded() {
        if needsTrackingAreaFlush {
            needsTrackingAreaFlush = false
            super.updateTrackingAreas()
        }
        if needsCursorRectFlush {
            needsCursorRectFlush = false
            window?.invalidateCursorRects(for: self)
        }
    }
}

private struct SettingsNativeScrollBridge: View {
    let spy: SettingsScrollSpy
    let controller: SettingsScrollController
    let query: String
    let isActive: Bool
    let contentKey: SettingsContentKey
    let visibleSections: [SettingsSection]
    let entries: [SettingsSlotEntry]
    let buildView: (SettingsSlotID) -> AnyView

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @EnvironmentObject private var appUpdater: K9AppUpdater
    @EnvironmentObject private var commandLineTool: K9CommandLineTool

    var body: some View {
        let fingerprint = SettingsRenderFingerprint(
            contentKey: contentKey,
            colorScheme: colorScheme,
            reduceMotion: reduceMotion,
            locale: locale
        )
        SettingsNativeScrollView(
            spy: spy,
            controller: controller,
            colorScheme: colorScheme,
            reduceMotion: reduceMotion,
            isActive: isActive,
            fingerprint: fingerprint,
            visibleSections: visibleSections,
            entries: entries,
            buildView: { slotID in
                AnyView(
                    buildView(slotID)
                        .focusEffectDisabled()
                        .environment(\.colorScheme, colorScheme)
                        .environment(\.locale, locale)
                        .environment(\.settingsSearchQuery, query)
                        .environmentObject(appUpdater)
                        .environmentObject(commandLineTool)
                )
            }
        )
    }
}

private struct SettingsNativeScrollView: NSViewRepresentable {
    let spy: SettingsScrollSpy
    let controller: SettingsScrollController
    let colorScheme: ColorScheme
    let reduceMotion: Bool
    let isActive: Bool
    let fingerprint: SettingsRenderFingerprint
    let visibleSections: [SettingsSection]
    let entries: [SettingsSlotEntry]
    let buildView: (SettingsSlotID) -> AnyView

    func makeCoordinator() -> Coordinator {
        Coordinator(spy: spy, colorScheme: colorScheme, reduceMotion: reduceMotion)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = SettingsNSScrollView(frame: .zero)
        let clipView = FlippedClipView(frame: .zero)
        let bg = Self.canvasNSColor(for: colorScheme)
        clipView.drawsBackground = true
        clipView.backgroundColor = bg
        clipView.wantsLayer = true
        clipView.postsBoundsChangedNotifications = true
        clipView.postsFrameChangedNotifications = true
        scrollView.contentView = clipView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.drawsBackground = true
        scrollView.backgroundColor = bg
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsetsZero
        scrollView.usesPredominantAxisScrolling = true
        scrollView.wantsLayer = true

        let documentView = FlippedDocumentView(frame: NSRect(x: 0, y: 0, width: 780, height: 1000))
        documentView.wantsLayer = true
        documentView.fillColor = bg
        scrollView.documentView = documentView

        let coordinator = context.coordinator
        coordinator.attach(scrollView: scrollView, documentView: documentView)
        coordinator.update(
            entries: entries,
            visibleSections: visibleSections,
            fingerprint: fingerprint,
            isActive: isActive,
            buildView: buildView,
            colorScheme: colorScheme,
            reduceMotion: reduceMotion,
            spy: spy,
            controller: controller
        )
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.update(
            entries: entries,
            visibleSections: visibleSections,
            fingerprint: fingerprint,
            isActive: isActive,
            buildView: buildView,
            colorScheme: colorScheme,
            reduceMotion: reduceMotion,
            spy: spy,
            controller: controller
        )
    }

    static func canvasNSColor(for colorScheme: ColorScheme) -> NSColor {
        NSColor(K9Surface.panelBackground(colorScheme))
    }

    @MainActor
    final class Coordinator: NSObject {
        private static let topPadding: CGFloat = 32
        private static let cullBuffer: CGFloat = 240

        private struct LayoutRow {
            let id: SettingsSlotID
            let section: SettingsSection?
            let isHeader: Bool
            let estimatedHeight: CGFloat
            var y: CGFloat
            var height: CGFloat
        }

        private final class CardSlot {
            let id: SettingsSlotID
            let hostingView: SettingsCardHostingView
            var width: CGFloat
            var measuredHeight: CGFloat?
            var lastAppliedGeneration: Int = -1
            var isAttached: Bool = false

            init(id: SettingsSlotID, hostingView: SettingsCardHostingView, width: CGFloat) {
                self.id = id
                self.hostingView = hostingView
                self.width = width
            }
        }

        var spy: SettingsScrollSpy
        var colorScheme: ColorScheme
        var reduceMotion: Bool
        weak var scrollView: SettingsNSScrollView?
        weak var documentView: FlippedDocumentView?

        private var buildView: (SettingsSlotID) -> AnyView = { _ in AnyView(EmptyView()) }
        private var visibleSections: [SettingsSection] = []
        private var rows: [LayoutRow] = []
        private var rowIndexByID: [SettingsSlotID: Int] = [:]
        private var slots: [SettingsSlotID: CardSlot] = [:]
        private var attachedIDs: Set<SettingsSlotID> = []
        private var contentGeneration: Int = 0
        private var viewportWidth: CGFloat = 780
        private var contentWidth: CGFloat = 740
        private var contentX: CGFloat = 20
        private var totalContentHeight: CGFloat = 1000
        private var prewarmWorkItem: DispatchWorkItem?
        private var lastFingerprint: SettingsRenderFingerprint?
        private var isActive: Bool = true
        private var heldTarget: SettingsScrollTarget?
        private var programmaticScrolls = 0

        init(spy: SettingsScrollSpy, colorScheme: ColorScheme, reduceMotion: Bool) {
            self.spy = spy
            self.colorScheme = colorScheme
            self.reduceMotion = reduceMotion
        }

        deinit {
            prewarmWorkItem?.cancel()
            NotificationCenter.default.removeObserver(self)
        }

        func attach(scrollView: SettingsNSScrollView, documentView: FlippedDocumentView) {
            self.scrollView = scrollView
            self.documentView = documentView
            let clipView = scrollView.contentView
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(clipViewBoundsDidChange(_:)),
                name: NSView.boundsDidChangeNotification,
                object: clipView
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(clipViewFrameDidChange(_:)),
                name: NSView.frameDidChangeNotification,
                object: clipView
            )
            scrollView.onActiveScrollChanged = { [weak self] isScrolling in
                self?.handleActiveScrollChanged(isScrolling)
            }
        }

        func update(
            entries: [SettingsSlotEntry],
            visibleSections: [SettingsSection],
            fingerprint: SettingsRenderFingerprint,
            isActive: Bool,
            buildView: @escaping (SettingsSlotID) -> AnyView,
            colorScheme: ColorScheme,
            reduceMotion: Bool,
            spy: SettingsScrollSpy,
            controller: SettingsScrollController
        ) {
            self.spy = spy
            self.reduceMotion = reduceMotion
            self.buildView = buildView
            self.visibleSections = visibleSections
            self.isActive = isActive

            controller.onScroll = { [weak self] target, animated in
                self?.scroll(to: target, animated: animated)
            }

            if self.colorScheme != colorScheme {
                self.colorScheme = colorScheme
                applyBackgroundColor(colorScheme)
            }

            guard isActive else {
                prewarmWorkItem?.cancel()
                prewarmWorkItem = nil
                return
            }

            if lastFingerprint == fingerprint {
                schedulePrewarmIfNeeded()
                return
            }

            lastFingerprint = fingerprint
            contentGeneration &+= 1

            syncViewportGeometry()

            var nextRows: [LayoutRow] = []
            nextRows.reserveCapacity(entries.count)
            var nextIndex: [SettingsSlotID: Int] = [:]
            nextIndex.reserveCapacity(entries.count)
            var cursorY = Self.topPadding
            for (idx, entry) in entries.enumerated() {
                let height = slots[entry.id]?.measuredHeight ?? entry.estimatedHeight
                nextRows.append(LayoutRow(
                    id: entry.id,
                    section: entry.section,
                    isHeader: entry.isHeader,
                    estimatedHeight: entry.estimatedHeight,
                    y: cursorY,
                    height: height
                ))
                nextIndex[entry.id] = idx
                cursorY += height
            }
            rows = nextRows
            rowIndexByID = nextIndex
            totalContentHeight = cursorY + K9Layout.pageBottomInset

            let activeIDs = Set(entries.map(\.id))
            for id in Array(attachedIDs) where !activeIDs.contains(id) {
                if let slot = slots[id] {
                    slot.hostingView.removeFromSuperviewWithoutNeedingDisplay()
                    slot.isAttached = false
                }
                attachedIDs.remove(id)
            }

            updateDocumentFrame(clampScroll: true)
            updateVisibleSlots(refreshAttachedRoots: true)
            pushSectionOffsetsToSpy()
            notifyScroll()
            settleHeldTarget()
            schedulePrewarmIfNeeded()
        }

        private func applyBackgroundColor(_ scheme: ColorScheme) {
            let bg = SettingsNativeScrollView.canvasNSColor(for: scheme)
            scrollView?.backgroundColor = bg
            (scrollView?.contentView as? FlippedClipView)?.backgroundColor = bg
            documentView?.fillColor = bg
        }

        private func syncViewportGeometry() {
            guard let scrollView else { return }
            let width = scrollView.contentView.bounds.width
            guard width > 0 else { return }
            let oldContentWidth = contentWidth
            viewportWidth = width
            contentWidth = max(1, min(width - K9Layout.pageGutter(for: width) * 2, K9Layout.formWidth))
            contentX = floor((width - contentWidth) / 2)

            if abs(contentWidth - oldContentWidth) >= 0.5 {
                for (id, slot) in slots where !attachedIDs.contains(id) {
                    slot.measuredHeight = nil
                }
            }
        }

        private func updateDocumentFrame(clampScroll: Bool) {
            guard let scrollView, let documentView else { return }
            let clipView = scrollView.contentView
            let viewportSize = clipView.bounds.size
            let width = max(viewportSize.width, 1)
            let documentHeight = max(totalContentHeight, viewportSize.height)
            let targetDocFrame = NSRect(x: 0, y: 0, width: width, height: documentHeight)
            if documentView.frame != targetDocFrame {
                programmaticScrolls += 1
                documentView.frame = targetDocFrame
                scrollView.reflectScrolledClipView(clipView)
                programmaticScrolls -= 1
            }
            if clampScroll {
                let maxOffsetY = max(0, documentHeight - viewportSize.height)
                if clipView.bounds.origin.y > maxOffsetY {
                    moveClip(to: maxOffsetY)
                }
            }
        }

        private func moveClip(to offsetY: CGFloat) {
            guard let scrollView else { return }
            programmaticScrolls += 1
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: offsetY))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            programmaticScrolls -= 1
        }

        private func rowIndex(for target: SettingsScrollTarget) -> Int? {
            switch target {
            case .top:
                return nil
            case .section(let section):
                return rows.firstIndex { $0.isHeader && $0.section == section }
            case .card(let kind):
                return rows.firstIndex { $0.id.card == kind }
            }
        }

        private func offsetY(forRow index: Int) -> CGFloat {
            let viewportHeight = scrollView?.contentView.bounds.height ?? 0
            let documentHeight = max(totalContentHeight, documentView?.frame.height ?? 0)
            let maxOffsetY = max(0, documentHeight - viewportHeight)
            return min(maxOffsetY, max(0, rows[index].y - Self.topPadding))
        }

        private func settleHeldTarget() {
            guard programmaticScrolls == 0, let heldTarget, let clipView = scrollView?.contentView,
                  clipView.bounds.width > 0, let index = rowIndex(for: heldTarget) else { return }
            spy.hold(rows[index].section)
            let targetY = offsetY(forRow: index)
            if abs(clipView.bounds.origin.y - targetY) >= 0.5 {
                moveClip(to: targetY)
            }
        }

        private func finishSettling() {
            guard programmaticScrolls == 0, lastFingerprint?.contentKey.settings != nil else { return }
            settleHeldTarget()
            heldTarget = nil
        }

        private func releaseHold() {
            heldTarget = nil
            spy.hold(nil)
        }

        private func makeContainer(for id: SettingsSlotID, width: CGFloat) -> SettingsCardHostContainer {
            SettingsCardHostContainer(
                width: width,
                content: buildView(id),
                onHeightChange: { [weak self] height in
                    self?.applyMeasuredHeight(for: id, height: height)
                }
            )
        }

        private func measureFittingHeight(_ hostingView: SettingsCardHostingView) -> CGFloat {
            hostingView.sizingOptions = .intrinsicContentSize
            let height = hostingView.fittingSize.height
            hostingView.sizingOptions = []
            return height
        }

        private func ensureSlot(for id: SettingsSlotID, refreshIfStale: Bool) -> CardSlot {
            if let existing = slots[id] {
                if refreshIfStale && (existing.lastAppliedGeneration != contentGeneration || abs(existing.width - contentWidth) >= 0.5) {
                    existing.width = contentWidth
                    existing.lastAppliedGeneration = contentGeneration
                    existing.hostingView.rootView = makeContainer(for: id, width: contentWidth)
                    let fit = ceil(measureFittingHeight(existing.hostingView))
                    if fit.isFinite && (fit > 0 || id == .banner) {
                        applyMeasuredHeight(for: id, height: fit)
                    }
                }
                return existing
            }
            let container = makeContainer(for: id, width: contentWidth)
            let hostingView = SettingsCardHostingView(rootView: container)
            hostingView.scrollView = scrollView
            hostingView.wantsLayer = true
            hostingView.sizingOptions = []
            hostingView.translatesAutoresizingMaskIntoConstraints = true
            let slot = CardSlot(id: id, hostingView: hostingView, width: contentWidth)
            slot.lastAppliedGeneration = contentGeneration
            slots[id] = slot
            let fit = ceil(measureFittingHeight(hostingView))
            if fit.isFinite && (fit > 0 || id == .banner) {
                applyMeasuredHeight(for: id, height: fit)
            }
            return slot
        }

        private func updateVisibleSlots(refreshAttachedRoots: Bool) {
            guard let scrollView, let documentView else { return }
            let clipBounds = scrollView.contentView.bounds
            let cullMinY = clipBounds.minY - Self.cullBuffer
            let cullMaxY = clipBounds.maxY + Self.cullBuffer

            var desiredIDs: Set<SettingsSlotID> = []
            desiredIDs.reserveCapacity(10)
            var desiredIndices: [Int] = []
            desiredIndices.reserveCapacity(10)
            for idx in rows.indices {
                let row = rows[idx]
                let bottom = row.y + row.height
                if bottom >= cullMinY && row.y <= cullMaxY {
                    desiredIDs.insert(row.id)
                    desiredIndices.append(idx)
                } else if row.y > cullMaxY {
                    break
                }
            }

            for id in Array(attachedIDs) where !desiredIDs.contains(id) {
                if let slot = slots[id] {
                    slot.hostingView.removeFromSuperviewWithoutNeedingDisplay()
                    slot.isAttached = false
                }
                attachedIDs.remove(id)
            }

            for idx in desiredIndices {
                guard idx < rows.count else { continue }
                let rowID = rows[idx].id
                let slot = ensureSlot(for: rowID, refreshIfStale: refreshAttachedRoots || !attachedIDs.contains(rowID))
                let currentRow = rows[idx]
                let frameHeight = currentRow.height > 0 ? currentRow.height : 1
                let targetFrame = NSRect(x: contentX, y: currentRow.y, width: contentWidth, height: frameHeight)
                if slot.hostingView.frame != targetFrame {
                    slot.hostingView.frame = targetFrame
                }
                if !slot.isAttached {
                    documentView.addSubview(slot.hostingView)
                    slot.isAttached = true
                    attachedIDs.insert(rowID)
                }
            }
        }

        private func applyMeasuredHeight(for id: SettingsSlotID, height: CGFloat) {
            guard height.isFinite, height > 0 || id == .banner, let index = rowIndexByID[id] else { return }
            let rounded = ceil(height)
            slots[id]?.measuredHeight = rounded
            let oldHeight = rows[index].height
            let delta = rounded - oldHeight
            guard abs(delta) >= 0.5 else { return }

            let wasAboveViewport: Bool
            if let clipBounds = scrollView?.contentView.bounds {
                wasAboveViewport = rows[index].y + oldHeight <= clipBounds.minY + 1
            } else {
                wasAboveViewport = false
            }

            rows[index].height = rounded
            for i in (index + 1)..<rows.count {
                rows[i].y += delta
            }
            totalContentHeight += delta

            for i in index..<rows.count {
                let row = rows[i]
                guard let slot = slots[row.id], slot.isAttached else { continue }
                let frameHeight = row.height > 0 ? row.height : 1
                let targetFrame = NSRect(x: contentX, y: row.y, width: contentWidth, height: frameHeight)
                if slot.hostingView.frame != targetFrame {
                    slot.hostingView.frame = targetFrame
                }
            }

            if wasAboveViewport, let clipView = scrollView?.contentView {
                moveClip(to: max(0, clipView.bounds.origin.y + delta))
            }

            updateDocumentFrame(clampScroll: false)
            pushSectionOffsetsToSpy()
            notifyScroll()
            settleHeldTarget()
        }

        private func pushSectionOffsetsToSpy() {
            var offsets: [SettingsSection: CGFloat] = [:]
            offsets.reserveCapacity(visibleSections.count)
            for row in rows where row.isHeader {
                if let section = row.section {
                    offsets[section] = row.y
                }
            }
            spy.updateLayout(sectionOffsets: offsets, visible: visibleSections)
        }

        private func schedulePrewarmIfNeeded() {
            prewarmWorkItem?.cancel()
            prewarmWorkItem = nil
            guard isActive, scrollView?.isActivelyScrolling == false else { return }
            guard hasUnwarmedRow() else {
                finishSettling()
                return
            }
            let item = DispatchWorkItem { [weak self] in
                self?.runPrewarmStep()
            }
            prewarmWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.016, execute: item)
        }

        private func hasUnwarmedRow() -> Bool {
            rows.contains { needsWarming($0.id) }
        }

        private func needsWarming(_ id: SettingsSlotID) -> Bool {
            guard let slot = slots[id] else { return true }
            return slot.measuredHeight == nil
                || slot.lastAppliedGeneration != contentGeneration
                || abs(slot.width - contentWidth) >= 0.5
        }

        private func warmRows(fillingViewportFrom index: Int) {
            let viewportHeight = scrollView?.contentView.bounds.height ?? 0
            var current = 0
            while current < rows.count, current <= index || rows[current].y < rows[index].y + viewportHeight {
                if needsWarming(rows[current].id) {
                    _ = ensureSlot(for: rows[current].id, refreshIfStale: true)
                }
                current += 1
            }
        }

        private func runPrewarmStep() {
            prewarmWorkItem = nil
            guard isActive, scrollView?.isActivelyScrolling == false else { return }
            for id in rows.map(\.id).filter(needsWarming).prefix(2) {
                _ = ensureSlot(for: id, refreshIfStale: true)
            }
            schedulePrewarmIfNeeded()
        }

        private func handleActiveScrollChanged(_ isScrolling: Bool) {
            if isScrolling {
                releaseHold()
                prewarmWorkItem?.cancel()
                prewarmWorkItem = nil
                return
            }
            for id in attachedIDs {
                slots[id]?.hostingView.flushDeferredTrackingIfNeeded()
            }
            schedulePrewarmIfNeeded()
        }

        func scroll(to target: SettingsScrollTarget, animated: Bool) {
            heldTarget = nil
            guard target != .top else {
                releaseHold()
                moveClip(to: 0)
                return
            }
            guard let clipView = scrollView?.contentView, clipView.bounds.width > 0,
                  let index = rowIndex(for: target) else {
                heldTarget = target
                return
            }
            spy.hold(rows[index].section)
            warmRows(fillingViewportFrom: index)
            heldTarget = target
            let targetY = offsetY(forRow: index)
            if animated && !reduceMotion {
                programmaticScrolls += 1
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.22
                    context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    context.allowsImplicitAnimation = true
                    clipView.animator().setBoundsOrigin(NSPoint(x: 0, y: targetY))
                } completionHandler: { [weak self] in
                    DispatchQueue.main.async {
                        self?.finishAnimatedScroll()
                    }
                }
            } else {
                moveClip(to: targetY)
                settleHeldTarget()
                schedulePrewarmIfNeeded()
            }
        }

        private func finishAnimatedScroll() {
            if let scrollView {
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
            programmaticScrolls -= 1
            updateVisibleSlots(refreshAttachedRoots: false)
            settleHeldTarget()
            schedulePrewarmIfNeeded()
        }

        @objc private func clipViewFrameDidChange(_ notification: Notification) {
            let oldContentWidth = contentWidth
            syncViewportGeometry()
            let contentWidthChanged = abs(contentWidth - oldContentWidth) >= 0.5
            updateDocumentFrame(clampScroll: true)
            updateVisibleSlots(refreshAttachedRoots: contentWidthChanged)
            notifyScroll()
            if contentWidthChanged {
                schedulePrewarmIfNeeded()
            }
            settleHeldTarget()
        }

        @objc private func clipViewBoundsDidChange(_ notification: Notification) {
            if programmaticScrolls == 0 {
                releaseHold()
            }
            updateVisibleSlots(refreshAttachedRoots: false)
            notifyScroll()
        }

        private func notifyScroll() {
            guard let scrollView else { return }
            let clipView = scrollView.contentView
            let offsetY = clipView.bounds.origin.y
            let viewportHeight = clipView.bounds.height
            let contentHeight = max(totalContentHeight, scrollView.documentView?.frame.height ?? 0)
            spy.handleScroll(offsetY: offsetY, viewportHeight: viewportHeight, contentHeight: contentHeight)
        }
    }
}

private struct SettingsCommandLineToolRefresher: View {
    @EnvironmentObject private var commandLineTool: K9CommandLineTool

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .onAppear {
                commandLineTool.refresh()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                commandLineTool.refresh()
            }
    }
}

private struct SettingsStatusBlockView: View {
    let store: K9Store

    var body: some View {
        if store.connectionState.isConnected, let error = store.settingsLoadError {
            K9Callout(
                hue: .red,
                symbolName: "exclamationmark.triangle.fill",
                title: String(localized: "Couldn't load settings"),
                message: error
            ) {
                SettingsActionButton(
                    title: String(localized: "Retry"),
                    symbolName: "arrow.clockwise",
                    isLoading: store.isLoadingSettings
                ) {
                    Task { await store.loadSettings(force: true) }
                }
            }
            .padding(.bottom, 20)
        } else if store.settings == nil {
            Group {
                if store.connectionState == .serverStopped {
                    K9EmptyRow(String(localized: "Projects, autonomy, providers, engines and simulators appear here once the K9 server runs."))
                        .padding(.horizontal, -K9Layout.cardInset)
                } else {
                    K9LoadingRow(message: store.offlineReason ?? String(localized: "Loading settings…"))
                }
            }
            .padding(.bottom, 20)
        }
    }
}

private struct SettingsUndoToastOverlay: View {
    let undo: SettingsUndo?
    let offlineReason: String?
    let onUndo: (SettingsUndo) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let undo {
                K9Toast(tone: .done, message: undo.message) {
                    K9TextButton(
                        title: String(localized: "Undo"),
                        disabledReason: undo.needsServer ? offlineReason : nil
                    ) {
                        onUndo(undo)
                    }
                }
                .frame(maxWidth: 340, alignment: .trailing)
                .padding(20)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: undo)
    }
}

private struct SettingsConfigProblemsDot: View {
    var body: some View {
        Circle()
            .fill(K9Hue.amber.symbolColor)
            .k9IconSlot(6, height: 6)
            .help(String(localized: "Configuration Problems"))
            .accessibilityLabel(String(localized: "Configuration Problems"))
    }
}

private struct SettingsCategoryPills: View {
    let spy: SettingsScrollSpy
    let sections: [SettingsSection]
    let availableSections: Set<SettingsSection>
    let unavailableReason: String
    let hasConfigProblems: Bool
    let onSelect: (SettingsSection) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selectionNamespace
    @State private var isAtStart = true
    @State private var isAtEnd = true

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .center, spacing: 4) {
                    ForEach(sections) { section in
                        pill(section)
                    }
                }
                .padding(.vertical, 2)
                .animation(K9Motion.selectionSpring(reduceMotion: reduceMotion), value: spy.activeSection)
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.x <= 1
            } action: { _, isAtStart in
                self.isAtStart = isAtStart
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.visibleRect.maxX >= geometry.contentSize.width - 1
            } action: { _, isAtEnd in
                self.isAtEnd = isAtEnd
            }
            .overlay(alignment: .leading) {
                edgeFade(.leading, isHidden: isAtStart)
            }
            .overlay(alignment: .trailing) {
                edgeFade(.trailing, isHidden: isAtEnd)
            }
            .onChange(of: spy.activeSection) { _, section in
                guard let section else { return }
                withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                    proxy.scrollTo(section.id, anchor: .center)
                }
            }
        }
    }

    private func edgeFade(_ side: K9EdgeFade.Side, isHidden: Bool) -> some View {
        K9EdgeFade(color: K9Surface.baseBackground(colorScheme), side: side, solidFraction: 0)
            .opacity(isHidden ? 0 : 1)
            .animation(K9Motion.hoverEase, value: isHidden)
    }

    private func pill(_ section: SettingsSection) -> some View {
        let isAvailable = availableSections.contains(section)
        return FilterPillView(
            title: section.title,
            isActive: isAvailable && spy.activeSection == section,
            count: 0,
            namespace: selectionNamespace,
            colorScheme: colorScheme,
            onSelect: { onSelect(section) }
        )
        .k9Disabled(isAvailable ? nil : unavailableReason)
        .opacity(isAvailable ? 1 : K9Layout.disabledOpacity)
        .overlay(alignment: .topTrailing) {
            if section == .projects, hasConfigProblems {
                SettingsConfigProblemsDot()
            }
        }
    }
}

private enum SettingsServerCommand {
    case start
    case stop
    case restart
}

private struct SettingsServerCardView: View {
    let store: K9Store
    let filter: SettingsFilter
    let showsRow: Bool
    let pendingPollInterval: Int?
    let rowError: String?

    @State private var timelineOrigin = Date()
    @State private var runningCommand: SettingsServerCommand?

    private var isConnected: Bool {
        store.connectionState.isConnected
    }

    private var pollIntervalPendingRestart: Bool {
        guard isConnected, let settings = store.settings else { return false }
        let configured = pendingPollInterval ?? settings.values.pollIntervalSeconds
        let effective = store.effectivePollIntervalSeconds ?? settings.server.pollIntervalEffectiveSeconds
        return configured != effective
    }

    var body: some View {
        SettingsGroup(kind: .server, hasNote: showsRow) {
            if showsRow {
                TimelineView(.periodic(from: timelineOrigin, by: 30)) { context in
                    SettingsRow(
                        title: store.connectionState.label,
                        tone: store.connectionState.tone,
                        detail: serverDetail(at: context.date),
                        chips: pollIntervalPendingRestart ? [.pendingRestart] : [],
                        error: rowError
                    ) {
                        serverButtons
                    }
                }
            }
            if filter.row("setupGuide") {
                if showsRow {
                    K9RowDivider()
                }
                SettingsRow(title: filter.title("setupGuide"), detail: filter.detail("setupGuide")) {
                    SettingsActionButton(title: String(localized: "Open Setup Guide"), symbolName: "arrow.right.circle", isQuiet: true) {
                        store.openSetupGuide()
                    }
                    .padding(.trailing, -K9QuietButtonStyle.inset)
                }
            }
        } note: {
            Text("K9 starts the server automatically when it opens.")
        }
        .onChange(of: store.connectionState) { _, state in
            if state != .connecting, !store.isPerformingAction {
                runningCommand = nil
            }
        }
    }

    @ViewBuilder
    private var serverButtons: some View {
        let isAvailable = !store.isPerformingAction && runningCommand == nil
        if isConnected || runningCommand == .restart {
            SettingsActionButton(
                title: String(localized: "Restart K9 Server"),
                symbolName: "arrow.clockwise",
                isEnabled: isAvailable,
                isLoading: runningCommand == .restart
            ) {
                run(.restart)
            }
            SettingsActionButton(
                title: String(localized: "Stop K9 Server"),
                symbolName: "stop.fill",
                isEnabled: isAvailable,
                isLoading: runningCommand == .stop
            ) {
                run(.stop)
            }
        } else {
            if runningCommand == nil, store.connectionState != .serverStopped {
                K9Spinner()
            }
            SettingsActionButton(
                title: String(localized: "Start K9 Server"),
                symbolName: "play.fill",
                isEnabled: isAvailable,
                isLoading: runningCommand == .start
            ) {
                run(.start)
            }
        }
    }

    private func run(_ command: SettingsServerCommand) {
        guard runningCommand == nil else { return }
        runningCommand = command
        Task {
            switch command {
            case .start: await store.startServer()
            case .stop: await store.stopServer()
            case .restart: await store.restartServer()
            }
            if store.connectionState != .connecting {
                runningCommand = nil
            }
        }
    }

    private func serverDetail(at date: Date) -> String? {
        guard isConnected, let pid = store.serverPid ?? store.settings?.server.pid else { return nil }
        let startedAt = K9Formatter.parseISO(store.serverStartedAt ?? store.settings?.server.startedAt) ?? date
        return String(localized: "PID \(String(pid)) · up \(K9Formatter.formatAge(startedAt, relativeTo: date))")
    }
}

private struct SettingsPollingRowView: View {
    let store: K9Store
    let settings: SettingsPayload
    let rowError: String?

    @State private var timelineOrigin = Date()

    var body: some View {
        let paused = store.serverPaused ?? settings.server.paused
        TimelineView(.periodic(from: timelineOrigin, by: 5)) { context in
            SettingsRow(
                title: String(localized: "GitHub Polling"),
                detail: pollingDetail(paused: paused, now: context.date),
                chips: paused ? [SettingsChip(text: String(localized: "Paused"), style: .badge)] : [],
                error: rowError
            ) {
                SettingsActionButton(
                    title: paused ? String(localized: "Resume Polling") : String(localized: "Pause Polling"),
                    symbolName: paused ? "play.fill" : "pause.fill",
                    isEnabled: store.connectionState.isConnected && !store.isPerformingAction,
                    isLoading: store.isPerforming(.pause) || store.isPerforming(.resume),
                    disabledReason: store.offlineReason
                ) {
                    Task { await store.togglePausePolling() }
                }
            }
        }
    }

    private func pollingDetail(paused: Bool, now: Date) -> String {
        if paused {
            return String(localized: "Resumes automatically when the server restarts.")
        }
        let interval = store.effectivePollIntervalSeconds ?? settings.server.pollIntervalEffectiveSeconds
        guard let lastTick = K9Formatter.parseISO(store.serverLastTickAt ?? settings.server.lastTickAt) else {
            return String(localized: "Every \(interval) seconds · Not synced yet")
        }
        return String(localized: "Every \(interval) seconds · Last sync \(K9Formatter.formatAge(lastTick, relativeTo: now)) ago")
    }
}

private struct SettingsPollIntervalRowView: View {
    let store: K9Store
    let settings: SettingsPayload
    let filter: SettingsFilter
    let value: Int
    let rowError: String?
    let onCommit: (Int) -> Void

    @State private var isRestarting = false

    var body: some View {
        let effective = store.effectivePollIntervalSeconds ?? settings.server.pollIntervalEffectiveSeconds
        let pendingRestart = store.connectionState.isConnected && value != effective
        SettingsRow(
            title: filter.title("pollInterval"),
            detail: filter.detail("pollInterval"),
            chips: pendingRestart ? [SettingsChip.pendingRestart] : [],
            error: rowError
        ) {
            if pendingRestart || isRestarting {
                SettingsActionButton(
                    title: String(localized: "Restart K9 Server"),
                    symbolName: "arrow.clockwise",
                    isEnabled: !store.isPerformingAction,
                    isLoading: isRestarting
                ) {
                    restart()
                }
            }
            SettingsStepperField(
                label: filter.title("pollInterval"),
                value: value,
                range: 15...86400,
                step: 15,
                unit: String(localized: "sec"),
                alignedUnits: SettingsStepperField.schedulingUnits,
                disabledReason: store.offlineReason,
                onCommit: onCommit
            )
        }
        .onChange(of: store.connectionState) { _, state in
            if state != .connecting, !store.isPerformingAction {
                isRestarting = false
            }
        }
    }

    private func restart() {
        guard !isRestarting else { return }
        isRestarting = true
        Task {
            await store.restartServer()
            if store.connectionState != .connecting {
                isRestarting = false
            }
        }
    }
}

private struct SettingsSchedulingCardView: View {
    let settings: SettingsPayload
    let filter: SettingsFilter
    let poolState: SettingsSimulatorPoolState
    let concurrency: Int
    let simulatorLimit: Int
    let stallTimeout: Int
    let tabClose: Int
    let concurrencyError: String?
    let simulatorLimitError: String?
    let stallTimeoutError: String?
    let tabCloseError: String?
    let disabledReason: String?
    let onApplyConcurrency: (Int) -> Void
    let onApplySimulatorLimit: (Int) -> Void
    let onApplyStallTimeout: (Int) -> Void
    let onApplyTabClose: (Int) -> Void

    var body: some View {
        let pooled = settings.simulators.filter { poolState.isOn($0) }
        let showConcurrency = filter.row("maxConcurrency")
        let showSimulatorLimit = filter.row("simulatorLimit")
        let showStall = filter.row("stallTimeout")
        let showTabClose = filter.row("tabClose")
        SettingsGroup(kind: .scheduling) {
            if showConcurrency {
                SettingsRow(
                    title: filter.title("maxConcurrency"),
                    detail: filter.detail("maxConcurrency"),
                    error: concurrencyError
                ) {
                    SettingsStepperField(
                        label: filter.title("maxConcurrency"),
                        value: concurrency,
                        range: 1...32,
                        unit: String(localized: "tasks"),
                        alignedUnits: SettingsStepperField.schedulingUnits,
                        disabledReason: disabledReason,
                        onCommit: onApplyConcurrency
                    )
                }
            }
            if showSimulatorLimit {
                if showConcurrency {
                    K9RowDivider()
                }
                SettingsRow(
                    title: filter.title("simulatorLimit"),
                    detail: simulatorLimitDetail(pooled),
                    chips: [simulatorPoolChip(pooled)],
                    error: simulatorLimitError
                ) {
                    SettingsStepperField(
                        label: filter.title("simulatorLimit"),
                        value: simulatorLimit,
                        range: 1...32,
                        unit: String(localized: "simulators"),
                        alignedUnits: SettingsStepperField.schedulingUnits,
                        disabledReason: disabledReason,
                        onCommit: onApplySimulatorLimit
                    )
                }
            }
            if showStall {
                if showConcurrency || showSimulatorLimit {
                    K9RowDivider()
                }
                SettingsRow(
                    title: filter.title("stallTimeout"),
                    detail: filter.detail("stallTimeout"),
                    error: stallTimeoutError
                ) {
                    SettingsStepperField(
                        label: filter.title("stallTimeout"),
                        value: stallTimeout,
                        range: 5...1440,
                        step: 5,
                        unit: String(localized: "min"),
                        alignedUnits: SettingsStepperField.schedulingUnits,
                        disabledReason: disabledReason,
                        onCommit: onApplyStallTimeout
                    )
                }
            }
            if showTabClose {
                if showConcurrency || showSimulatorLimit || showStall {
                    K9RowDivider()
                }
                SettingsRow(
                    title: filter.title("tabClose"),
                    detail: filter.detail("tabClose"),
                    error: tabCloseError
                ) {
                    SettingsStepperField(
                        label: filter.title("tabClose"),
                        value: tabClose,
                        range: 5...1440,
                        step: 5,
                        unit: String(localized: "min"),
                        alignedUnits: SettingsStepperField.schedulingUnits,
                        disabledReason: disabledReason,
                        onCommit: onApplyTabClose
                    )
                }
            }
        }
    }

    private func simulatorLimitDetail(_ pooled: [SettingsSimulator]) -> String? {
        let detail = filter.detail("simulatorLimit")
        if let detail, simulatorLimit > pooled.count {
            return String(localized: "\(detail) The simulator pool is \(simulatorLimit - pooled.count) short of this limit, so extra tasks wait in the queue.")
        }
        return detail
    }

    private func simulatorPoolChip(_ pooled: [SettingsSimulator]) -> SettingsChip {
        let iPhones = pooled.filter { $0.family == "iphone" }.count
        return SettingsChip(text: String(localized: "Simulator Pool: \(iPhones) iPhones"))
    }
}

private struct SettingsSimulatorPoolCardView: View {
    let store: K9Store
    let settings: SettingsPayload
    let filter: SettingsFilter
    let poolState: SettingsSimulatorPoolState
    let simulatorNames: [String]
    let simulatorUdids: [String]
    let rowErrors: [String: String]
    let disabledReason: String?
    let onApply: ([String: JSONValue], String, ((Bool) -> Void)?) -> Void
    let onNewSimulator: () -> Void

    var body: some View {
        let simulators = settings.simulators
        let leasesByUdid = store.simulatorLeaseByUdid
        let primary = simulators.filter { $0.inPool || poolState.stickySimulators.contains($0.udid) }
        let others = simulators.filter { !$0.inPool && !poolState.stickySimulators.contains($0.udid) }
        let visiblePrimary = primary.filter { filter.row(rowID($0)) }
        let isSearching = !filter.query.isEmpty
        let visibleOthers = isSearching ? others.filter { filter.row(rowID($0)) } : others
        let pooled = simulators.filter { poolState.isOn($0) }
        let leased = pooled.filter { (leasesByUdid[$0.udid]?.taskId ?? $0.leasedTaskId) != nil }.count
        let showEmpty = simulators.isEmpty && filter.row("simulatorsEmpty")
        let hasPrimaryOrEmpty = showEmpty || !visiblePrimary.isEmpty
        SettingsGroup(kind: .simulatorPool) {
            HStack(alignment: .center, spacing: 8) {
                Text(String(localized: "\(String(leased))/\(String(pooled.count)) in use"))
                    .font(.k9(.meta, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.secondary)
                SettingsActionButton(
                    title: String(localized: "Create Simulator…"),
                    symbolName: "plus",
                    isEnabled: disabledReason == nil,
                    disabledReason: disabledReason,
                    action: onNewSimulator
                )
            }
        } rows: {
            if showEmpty {
                K9EmptyRow(String(localized: "No available iOS simulators were found on this Mac."))
            }
            ForEach(Array(visiblePrimary.enumerated()), id: \.element.id) { index, simulator in
                if index > 0 || showEmpty {
                    K9RowDivider()
                }
                simulatorRow(simulator, leasesByUdid: leasesByUdid)
            }
            if isSearching {
                ForEach(Array(visibleOthers.enumerated()), id: \.element.id) { index, simulator in
                    if index > 0 || hasPrimaryOrEmpty {
                        K9RowDivider()
                    }
                    simulatorRow(simulator, leasesByUdid: leasesByUdid)
                }
            } else if !others.isEmpty {
                if hasPrimaryOrEmpty {
                    K9RowDivider()
                }
                SettingsMoreRow(
                    title: poolState.showsAllSimulators
                        ? String(localized: "Hide Other Simulators")
                        : String(localized: "Show \(others.count) More Simulators"),
                    isExpanded: poolState.showsAllSimulators
                ) {
                    poolState.showsAllSimulators.toggle()
                }
                if poolState.showsAllSimulators {
                    ForEach(others) { simulator in
                        K9RowDivider()
                        simulatorRow(simulator, leasesByUdid: leasesByUdid)
                    }
                }
            }
        } note: {
            Text("Simulators that are on are assigned to tasks, up to Max Simulators in Use at once. If none are on or none of them can be found, K9 uses simulators with iPhone in the name, up to that limit (at least 2).")
        }
    }

    private func rowID(_ simulator: SettingsSimulator) -> String {
        "simulator:\(simulator.udid)"
    }

    private func simulatorRow(_ simulator: SettingsSimulator, leasesByUdid: [String: SimulatorLease]) -> some View {
        let isAuto = simulator.inPool && simulator.poolReason == "auto"
        let isAutoTablet = isAuto && simulator.family == "ipad"
        let leasedTaskId = leasesByUdid[simulator.udid]?.taskId ?? simulator.leasedTaskId
        var subtitle = "\(simulator.model) · \(K9Formatter.simulatorRuntime(simulator.runtime))"
        if isAutoTablet {
            subtitle += " · " + String(localized: "Added automatically when the pool has no iPad")
        } else if isAuto {
            subtitle += " · " + String(localized: "Picked automatically")
        }
        return SettingsSimulatorRow(
            simulator: simulator,
            subtitle: subtitle,
            isOn: poolState.isOn(simulator),
            isLeased: leasedTaskId != nil,
            task: leasedTaskId.flatMap { store.task(for: $0) },
            disabledReason: disabledReason
                ?? (isAutoTablet ? String(localized: "Added automatically while no iPad is on in the pool") : nil),
            error: rowErrors[rowID(simulator)],
            onToggle: { isOn in
                toggleSimulator(simulator, isOn: isOn)
            },
            onOpenTask: { task in
                store.jumpToTaskDetail(task)
            }
        )
    }

    private func toggleSimulator(_ simulator: SettingsSimulator, isOn: Bool) {
        guard disabledReason == nil else { return }
        let namesKey = "simulators.names"
        let udidsKey = "simulators.udids"
        let all = settings.simulators
        var names = simulatorNames
        var udids = simulatorUdids

        func isUniqueName(_ candidate: SettingsSimulator) -> Bool {
            all.filter { $0.name == candidate.name }.count == 1
        }

        func include(_ candidate: SettingsSimulator) {
            if isUniqueName(candidate) {
                if !names.contains(candidate.name) {
                    names.append(candidate.name)
                }
            } else if !udids.contains(candidate.udid) {
                udids.append(candidate.udid)
            }
        }

        let hasExplicitPool = all.contains { $0.inPool && ($0.poolReason == "name" || $0.poolReason == "udid") }
        if !hasExplicitPool {
            for candidate in all where candidate.inPool && candidate.poolReason == "auto" && candidate.family != "ipad" {
                include(candidate)
            }
        }

        if isOn {
            include(simulator)
        } else {
            udids.removeAll { $0 == simulator.udid }
            if isUniqueName(simulator) || simulator.poolReason == "name" {
                names.removeAll { $0 == simulator.name }
            }
        }

        let udid = simulator.udid
        poolState.simulatorDraft[udid] = isOn
        poolState.stickySimulators.insert(udid)
        let changes: [String: JSONValue] = [
            namesKey: .array(names.map { .string($0) }),
            udidsKey: .array(udids.map { .string($0) })
        ]
        onApply(changes, rowID(simulator)) { _ in
            poolState.simulatorDraft[udid] = nil
        }
    }
}

private struct SettingsMoreRow: View {
    let title: String
    let isExpanded: Bool
    let onToggle: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button {
            withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                onToggle()
            }
        } label: {
            HStack(alignment: .center, spacing: 6) {
                K9DisclosureChevron(isExpanded: isExpanded, isHighlighted: isHovered)
                Text(title)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(isHovered ? K9TextColor.primary : K9TextColor.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, K9Layout.cardInset - 4)
            .padding(.vertical, 4)
            .background(
                K9RowBackground(isSelected: false, isHovered: isHovered, colorScheme: colorScheme)
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(4)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .accessibilityValue(isExpanded ? String(localized: "Expanded") : String(localized: "Collapsed"))
    }
}

private struct SettingsSkillsCardView: View {
    let skills: [SettingsSkill]
    let disabled: [String]
    let hasShell: Bool
    let filter: SettingsFilter
    let listState: SettingsSkillsListState
    let rowErrors: [String: String]
    let disabledReason: String?
    let onApply: ([String], String) -> Void
    let onSetAll: ([String], Bool) -> Void

    static let bulkRowID = "skillsBulk"
    private static let collapsedCount = 8
    private static let collapseThreshold = 12

    static func rowID(_ name: String) -> String {
        "skill:\(name)"
    }

    var body: some View {
        let off = Set(disabled)
        let isSearching = !filter.query.isEmpty
        let matching = skills.filter { filter.row(Self.rowID($0.name)) }
        let collapses = !isSearching && skills.count > Self.collapseThreshold
        let visible = collapses && !listState.showsAll ? Array(matching.prefix(Self.collapsedCount)) : matching
        let onCount = skills.filter { !off.contains($0.name) }.count
        let showEmpty = skills.isEmpty && filter.row("skillsEmpty")
        let bulkError = rowErrors[Self.bulkRowID] ?? ""
        SettingsGroup(kind: .skills) {
            if !skills.isEmpty {
                HStack(alignment: .center, spacing: 8) {
                    Text(String(localized: "\(String(onCount))/\(String(skills.count)) on"))
                        .font(.k9(.meta, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.secondary)
                    if !isSearching {
                        if onCount < skills.count {
                            SettingsActionButton(
                                title: String(localized: "Turn On All"),
                                isEnabled: disabledReason == nil,
                                disabledReason: disabledReason
                            ) {
                                setAll(isOn: true)
                            }
                        }
                        if onCount > 0 {
                            SettingsActionButton(
                                title: String(localized: "Turn Off All"),
                                isEnabled: disabledReason == nil,
                                disabledReason: disabledReason
                            ) {
                                setAll(isOn: false)
                            }
                        }
                    }
                }
            }
        } rows: {
            if showEmpty {
                K9EmptyRow(String(localized: "No skills were found on this Mac."))
            }
            if !bulkError.isEmpty {
                K9InlineError(message: bulkError)
                    .padding(.horizontal, K9Layout.cardInset)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                K9RowDivider()
            }
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, skill in
                if index > 0 {
                    K9RowDivider()
                }
                SettingsSkillRow(
                    skill: skill,
                    isOn: !off.contains(skill.name),
                    disabledReason: disabledReason,
                    error: rowErrors[Self.rowID(skill.name)],
                    onToggle: { isOn in
                        toggle(skill, isOn: isOn)
                    }
                )
            }
            if collapses, matching.count > Self.collapsedCount {
                K9RowDivider()
                SettingsMoreRow(
                    title: listState.showsAll
                        ? String(localized: "Show Fewer Skills")
                        : String(localized: "Show \(matching.count - Self.collapsedCount) More Skills"),
                    isExpanded: listState.showsAll
                ) {
                    listState.showsAll.toggle()
                }
            }
        } note: {
            Text(
                hasShell
                    ? "The K9 Agent gets the name and description of every skill that is on with each message, and reads a skill's instructions when a request matches it or you name the skill. It runs a skill's commands itself, and hands code changes and long work to a coding agent."
                    : "The K9 Agent gets the name and description of every skill that is on with each message, and reads a skill's instructions when a request matches it or you name the skill. It has no shell, so it hands steps that need commands or file edits to a coding agent."
            )
            Text("K9 looks in `~/.agents/skills`, `~/.pi/agent/skills`, `~/.claude/skills`, `~/.codex/skills`, `~/.gemini/skills` and `~/.gemini/antigravity/skills`. A skill you install later is on from the start.")
        }
    }

    private func toggle(_ skill: SettingsSkill, isOn: Bool) {
        guard disabledReason == nil else { return }
        var next = disabled.filter { $0 != skill.name }
        if !isOn {
            next.append(skill.name)
        }
        onApply(next, Self.rowID(skill.name))
    }

    private func setAll(isOn: Bool) {
        guard disabledReason == nil else { return }
        let names = Set(skills.map(\.name))
        var next = disabled.filter { !names.contains($0) }
        if !isOn {
            next.append(contentsOf: skills.map(\.name))
        }
        onSetAll(next, isOn)
    }
}

private struct SettingsSkillRow: View {
    let skill: SettingsSkill
    let isOn: Bool
    let disabledReason: String?
    let error: String?
    let onToggle: (Bool) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .center, spacing: 6) {
                    SettingsHighlightedText(text: skill.name)
                        .font(.k9(.body))
                        .foregroundStyle(K9TextColor.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if skill.byNameOnly {
                        K9MetaTag(text: String(localized: "On Request Only"))
                            .fixedSize()
                            .help(String(localized: "The skill's author marked it for use on request only, so the K9 Agent loads it only when you name it."))
                    }
                }
                SettingsHighlightedText(text: skill.description)
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .help("\(skill.description)\n\n\(skill.location)")
                if let error, !error.isEmpty {
                    Text(error)
                        .font(.k9(.meta, weight: .medium))
                        .foregroundStyle(K9Hue.red.textColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Toggle(skill.name, isOn: Binding(get: { isOn }, set: { onToggle($0) }))
                .labelsHidden()
                .toggleStyle(SettingsSwitchToggleStyle())
                .k9Disabled(disabledReason)
        }
        .padding(.horizontal, K9Layout.cardInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SettingsTerminalFontCardView: View {
    let terminalManager: K9TerminalManager
    let fontState: SettingsTerminalFontState
    let filter: SettingsFilter
    let onMatch: (K9TerminalAppearance) -> Void

    var body: some View {
        let appearance = terminalManager.appearance
        let isMatched = fontState.rexDefaults == appearance
        let showFamily = filter.row("terminalFontFamily")
        let showSize = filter.row("terminalFontSize")
        let showLineHeight = filter.row("terminalLineHeight")
        let showThicken = filter.row("terminalThicken")
        SettingsGroup(kind: .terminalFont) {
            SettingsActionButton(
                title: String(localized: "Match Rex.app"),
                isEnabled: !isMatched
            ) {
                terminalManager.matchRexApp()
                fontState.rexDefaults = terminalManager.appearance
                if terminalManager.appearance != appearance {
                    onMatch(appearance)
                }
            }
            .help(
                isMatched
                    ? String(localized: "The terminal already matches Rex.app.")
                    : String(localized: "Use Rex.app's font, size, stroke and cursor style, and reset the other terminal settings to their defaults.")
            )
        } rows: {
            if showFamily {
                SettingsRow(title: filter.title("terminalFontFamily"), detail: filter.detail("terminalFontFamily"), showsTitle: false) {
                    K9MenuPicker(
                        filter.title("terminalFontFamily"),
                        value: appearance.fontFamily,
                        selection: Binding(
                            get: { appearance.fontFamily },
                            set: { family in
                                terminalManager.appearance.fontFamily = family
                            }
                        )
                    ) {
                        ForEach(fontState.choices(including: appearance.fontFamily), id: \.self) { family in
                            Text(verbatim: family)
                                .font(.custom(family, fixedSize: NSFont.systemFontSize))
                                .tag(family)
                        }
                    }
                    .controlSize(.small)
                    .fixedSize()
                }
            }
            if showSize {
                if showFamily {
                    K9RowDivider()
                }
                SettingsRow(title: filter.title("terminalFontSize"), detail: filter.detail("terminalFontSize")) {
                    SettingsStepperField(
                        label: filter.title("terminalFontSize"),
                        value: appearance.fontSize,
                        range: K9TerminalAppearance.fontSizeRange,
                        unit: String(localized: "pt")
                    ) { newValue in
                        terminalManager.appearance.fontSize = newValue
                    }
                }
            }
            if showLineHeight {
                if showFamily || showSize {
                    K9RowDivider()
                }
                SettingsRow(title: filter.title("terminalLineHeight"), detail: filter.detail("terminalLineHeight")) {
                    SettingsStepperField(
                        label: filter.title("terminalLineHeight"),
                        value: appearance.lineHeight,
                        range: K9TerminalAppearance.lineHeightRange,
                        step: K9TerminalAppearance.lineHeightStep,
                        unit: "%"
                    ) { newValue in
                        terminalManager.appearance.lineHeight = newValue
                    }
                }
            }
            if showThicken {
                if showFamily || showSize || showLineHeight {
                    K9RowDivider()
                }
                SettingsRow(title: filter.title("terminalThicken"), detail: filter.detail("terminalThicken")) {
                    Toggle(filter.title("terminalThicken"), isOn: Binding(
                        get: { terminalManager.appearance.fontThicken },
                        set: { terminalManager.appearance.fontThicken = $0 }
                    ))
                    .labelsHidden()
                    .toggleStyle(SettingsSwitchToggleStyle())
                }
            }
        }
    }
}

private struct SettingsTerminalCursorCardView: View {
    let terminalManager: K9TerminalManager
    let filter: SettingsFilter

    var body: some View {
        let showStyle = filter.row("terminalCursorStyle")
        let showBlink = filter.row("terminalCursorBlink")
        SettingsGroup(kind: .terminalCursor) {
            if showStyle {
                SettingsRow(title: filter.title("terminalCursorStyle"), detail: filter.detail("terminalCursorStyle")) {
                    K9SegmentedPicker(filter.title("terminalCursorStyle"), selection: Binding(
                        get: { terminalManager.appearance.cursorStyle },
                        set: { terminalManager.appearance.cursorStyle = $0 }
                    )) {
                        ForEach(K9TerminalCursorStyle.allCases, id: \.self) { style in
                            Text(style.settingsTitle)
                                .tag(style)
                        }
                    }
                    .controlSize(.small)
                }
            }
            if showBlink {
                if showStyle {
                    K9RowDivider()
                }
                SettingsRow(title: filter.title("terminalCursorBlink"), detail: filter.detail("terminalCursorBlink")) {
                    Toggle(filter.title("terminalCursorBlink"), isOn: Binding(
                        get: { terminalManager.appearance.cursorBlink },
                        set: { terminalManager.appearance.cursorBlink = $0 }
                    ))
                    .labelsHidden()
                    .toggleStyle(SettingsSwitchToggleStyle())
                }
            }
        }
    }
}

private struct SettingsTerminalColorsCardView: View {
    let terminalManager: K9TerminalManager
    let filter: SettingsFilter

    var body: some View {
        let appearance = terminalManager.appearance
        let isCustom = appearance.colorSource == .custom
        let disabledReason = isCustom ? nil : String(localized: "Set Colors to Custom to pick a theme.")
        let showSource = filter.row("terminalColorSource")
        let showLight = filter.row("terminalLightTheme")
        let showDark = filter.row("terminalDarkTheme")
        SettingsGroup(kind: .terminalColors) {
            if showSource {
                SettingsRow(
                    title: filter.title("terminalColorSource"),
                    detail: colorSourceDescription(appearance.colorSource),
                    showsTitle: false
                ) {
                    K9SegmentedPicker(filter.title("terminalColorSource"), selection: Binding(
                        get: { terminalManager.appearance.colorSource },
                        set: { terminalManager.appearance.colorSource = $0 }
                    )) {
                        ForEach(K9TerminalColorSource.allCases, id: \.self) { source in
                            Text(source.settingsTitle)
                                .tag(source)
                        }
                    }
                    .controlSize(.small)
                }
            }
            if showLight {
                if showSource {
                    K9RowDivider()
                }
                SettingsRow(title: filter.title("terminalLightTheme"), detail: filter.detail("terminalLightTheme"), isDimmed: !isCustom) {
                    SettingsTerminalThemePicker(
                        title: filter.title("terminalLightTheme"),
                        dark: false,
                        selection: appearance.lightTheme,
                        disabledReason: disabledReason
                    ) { name in
                        terminalManager.appearance.lightTheme = name
                    }
                }
            }
            if showDark {
                if showSource || showLight {
                    K9RowDivider()
                }
                SettingsRow(title: filter.title("terminalDarkTheme"), detail: filter.detail("terminalDarkTheme"), isDimmed: !isCustom) {
                    SettingsTerminalThemePicker(
                        title: filter.title("terminalDarkTheme"),
                        dark: true,
                        selection: appearance.darkTheme,
                        disabledReason: disabledReason
                    ) { name in
                        terminalManager.appearance.darkTheme = name
                    }
                }
            }
        }
    }

    private func colorSourceDescription(_ source: K9TerminalColorSource) -> String {
        switch source {
        case .rex:
            return String(localized: "Live Rex tabs use the colors each Rex terminal reports, the same ones Rex.app shows. Local shells use the most recent Rex colors.")
        case .custom:
            return String(localized: "K9 also sends these colors to the Rex server while it controls a terminal, so programs see the same colors.")
        }
    }
}

private struct SettingsTerminalPaddingCardView: View {
    let terminalManager: K9TerminalManager
    let filter: SettingsFilter

    var body: some View {
        let appearance = terminalManager.appearance
        let showX = filter.row("terminalPaddingX")
        let showY = filter.row("terminalPaddingY")
        SettingsGroup(kind: .terminalPadding) {
            if showX {
                SettingsRow(title: filter.title("terminalPaddingX"), detail: filter.detail("terminalPaddingX")) {
                    SettingsStepperField(
                        label: filter.title("terminalPaddingX"),
                        value: appearance.paddingX,
                        range: K9TerminalAppearance.paddingRange,
                        unit: String(localized: "pt")
                    ) { newValue in
                        terminalManager.appearance.paddingX = newValue
                    }
                }
            }
            if showY {
                if showX {
                    K9RowDivider()
                }
                SettingsRow(title: filter.title("terminalPaddingY"), detail: filter.detail("terminalPaddingY")) {
                    SettingsStepperField(
                        label: filter.title("terminalPaddingY"),
                        value: appearance.paddingY,
                        range: K9TerminalAppearance.paddingRange,
                        unit: String(localized: "pt")
                    ) { newValue in
                        terminalManager.appearance.paddingY = newValue
                    }
                }
            }
        }
    }
}

private struct SettingsUpdatesCardView: View {
    let filter: SettingsFilter
    @EnvironmentObject private var appUpdater: K9AppUpdater

    private var disabledReason: String? {
        K9AppUpdater.isEnabled ? nil : String(localized: "Development builds don't check for updates.")
    }

    var body: some View {
        let showVersion = filter.row("appVersion")
        let showAuto = filter.row("automaticUpdates")
        SettingsGroup(kind: .updates, hasNote: !K9AppUpdater.isEnabled) {
            if showVersion {
                SettingsRow(title: filter.title("appVersion"), detail: filter.detail("appVersion")) {
                    SettingsActionButton(
                        title: String(localized: "Check Now"),
                        symbolName: "arrow.clockwise",
                        isEnabled: K9AppUpdater.isEnabled && appUpdater.canCheckForUpdates,
                        disabledReason: disabledReason
                    ) {
                        appUpdater.checkForUpdates()
                    }
                }
            }
            if showAuto {
                if showVersion {
                    K9RowDivider()
                }
                SettingsRow(title: filter.title("automaticUpdates"), detail: filter.detail("automaticUpdates"), isDimmed: !K9AppUpdater.isEnabled) {
                    Toggle(filter.title("automaticUpdates"), isOn: Binding(
                        get: { appUpdater.automaticallyChecksForUpdates },
                        set: { appUpdater.setAutomaticallyChecksForUpdates($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(SettingsSwitchToggleStyle())
                    .k9Disabled(disabledReason)
                }
            }
        } note: {
            Text("Development builds don't check for updates.")
        }
    }
}

private struct SettingsCommandLineToolCardView: View {
    let filter: SettingsFilter
    @EnvironmentObject private var commandLineTool: K9CommandLineTool

    var body: some View {
        SettingsGroup(kind: .commandLineTool) {
            if filter.row("commandLineTool") {
                SettingsRow(
                    title: filter.title("commandLineTool"),
                    detail: commandLineToolDetail,
                    chips: [commandLineToolChip]
                ) {
                    if commandLineTool.status != .installed {
                        SettingsActionButton(
                            title: String(localized: "Install Command Line Tool…"),
                            symbolName: "arrow.down.to.line",
                            isEnabled: commandLineTool.canInstall,
                            disabledReason: commandLineToolDetail
                        ) {
                            commandLineTool.install()
                        }
                    }
                }
            }
        } note: {
            Text("Agents call the k9 tool inside K9 directly, so they don't need this link.")
        }
    }

    private var commandLineToolChip: SettingsChip {
        switch commandLineTool.status {
        case .installed:
            return SettingsChip(text: String(localized: "Installed"), tone: .green, style: .badge)
        case .notInstalled:
            return SettingsChip(text: String(localized: "Not Installed"), tone: .gray, style: .badge)
        case .linkedElsewhere, .otherFile:
            return SettingsChip(text: String(localized: "Points Elsewhere"), tone: .amber, style: .badge)
        case .unavailable, .temporaryLocation:
            return SettingsChip(text: String(localized: "Unavailable"), tone: .gray, style: .badge)
        }
    }

    private var commandLineToolDetail: String {
        let path = K9CommandLineTool.linkPath
        switch commandLineTool.status {
        case .installed:
            return String(localized: "\(path) runs the k9 tool inside this copy of K9.")
        case .notInstalled:
            return String(localized: "Adds a link at \(path) so you can run k9 in any terminal. Asks for an administrator password.")
        case .linkedElsewhere(let destination):
            return String(localized: "\(path) points to \(destination). Installing replaces it after you confirm.")
        case .otherFile:
            return String(localized: "\(path) is a file that wasn't installed by K9. Installing replaces it after you confirm.")
        case .unavailable:
            return String(localized: "This build of K9 doesn't include the k9 tool. Release builds do.")
        case .temporaryLocation:
            return String(localized: "Move K9 to the Applications folder before installing the k9 command.")
        }
    }
}

struct SettingsCategoryList: View {
    let spy: SettingsScrollSpy
    let sections: [SettingsSection]
    let availableSections: Set<SettingsSection>
    let unavailableReason: String
    let hasConfigProblems: Bool
    let onSelect: (SettingsSection) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredSection: SettingsSection?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(sections) { section in
                row(section)
            }
        }
    }

    private func row(_ section: SettingsSection) -> some View {
        let isAvailable = availableSections.contains(section)
        let isSelected = isAvailable && spy.activeSection == section
        let isHovered = isAvailable && hoveredSection == section

        return Button {
            onSelect(section)
        } label: {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: section.symbolName)
                    .font(.k9Icon(K9IconSize.standard, weight: .regular))
                    .foregroundStyle(isAvailable ? (isSelected ? K9TextColor.primary : K9TextColor.secondary) : K9TextColor.disabled)
                    .k9IconSlot(18)
                Text(section.title)
                    .font(.k9(.body))
                    .foregroundStyle(isAvailable ? K9TextColor.primary : K9TextColor.disabled)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                if section == .projects, hasConfigProblems {
                    SettingsConfigProblemsDot()
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: K9TextScale.shared.scaled(30))
            .background(
                K9RowBackground(isSelected: isSelected, isHovered: isHovered, colorScheme: colorScheme)
                    .animation(K9Motion.selectionSpring(reduceMotion: reduceMotion), value: isSelected)
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
        }
        .buttonStyle(K9BareButtonStyle())
        .k9Disabled(isAvailable ? nil : unavailableReason)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                hoveredSection = hovering ? section : (hoveredSection == section ? nil : hoveredSection)
            }
        }
    }
}

struct SettingsGroup<Trailing: View, Rows: View, Note: View>: View {
    let kind: SettingsCardKind
    let showsTitle: Bool
    let hasNote: Bool
    let trailing: Trailing
    let rows: Rows
    let note: Note

    init(
        kind: SettingsCardKind,
        showsTitle: Bool = true,
        hasNote: Bool = true,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder rows: () -> Rows,
        @ViewBuilder note: () -> Note
    ) {
        self.kind = kind
        self.showsTitle = showsTitle
        self.hasNote = hasNote && Note.self != EmptyView.self
        self.trailing = trailing()
        self.rows = rows()
        self.note = note()
    }

    var body: some View {
        if showsTitle {
            K9Section(title: kind.title) {
                trailing
            } content: {
                content
                    .padding(.top, 4)
            }
        } else {
            content
                .padding(.horizontal, -K9Layout.cardInset)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            rows
            if hasNote {
                VStack(alignment: .leading, spacing: 4) {
                    note
                }
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, K9Layout.cardInset)
                .padding(.top, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

extension SettingsGroup where Trailing == EmptyView, Note == EmptyView {
    init(kind: SettingsCardKind, showsTitle: Bool = true, @ViewBuilder rows: () -> Rows) {
        self.init(kind: kind, showsTitle: showsTitle, hasNote: false, trailing: { EmptyView() }, rows: rows, note: { EmptyView() })
    }
}

extension SettingsGroup where Trailing == EmptyView {
    init(
        kind: SettingsCardKind,
        showsTitle: Bool = true,
        hasNote: Bool = true,
        @ViewBuilder rows: () -> Rows,
        @ViewBuilder note: () -> Note
    ) {
        self.init(kind: kind, showsTitle: showsTitle, hasNote: hasNote, trailing: { EmptyView() }, rows: rows, note: note)
    }
}

extension SettingsGroup where Note == EmptyView {
    init(kind: SettingsCardKind, @ViewBuilder trailing: () -> Trailing, @ViewBuilder rows: () -> Rows) {
        self.init(kind: kind, hasNote: false, trailing: trailing, rows: rows, note: { EmptyView() })
    }
}

struct SettingsRow<Control: View, Footer: View>: View {
    let title: String
    let tone: K9StatusTone?
    let detail: String?
    let chips: [SettingsChip]
    let error: String?
    let isDimmed: Bool
    let indent: CGFloat
    let showsTitle: Bool
    let hasQuietControls: Bool
    let control: Control
    let footer: Footer
    @Environment(\.settingsSearchQuery) private var searchQuery

    init(
        title: String,
        tone: K9StatusTone? = nil,
        detail: String? = nil,
        chips: [SettingsChip] = [],
        error: String? = nil,
        isDimmed: Bool = false,
        indent: CGFloat = 0,
        showsTitle: Bool = true,
        hasQuietControls: Bool = false,
        @ViewBuilder control: () -> Control,
        @ViewBuilder footer: () -> Footer
    ) {
        self.title = title
        self.tone = tone
        self.detail = detail
        self.chips = chips
        self.error = error
        self.isDimmed = isDimmed
        self.indent = indent
        self.showsTitle = showsTitle
        self.hasQuietControls = hasQuietControls
        self.control = control()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    labelBlock
                        .frame(minWidth: 160, idealWidth: 160, maxWidth: .infinity, alignment: .leading)

                    controls
                        .fixedSize(horizontal: true, vertical: false)
                        .layoutPriority(1)
                }

                VStack(alignment: .leading, spacing: 8) {
                    labelBlock
                        .frame(maxWidth: .infinity, alignment: .leading)

                    controls
                        .padding(.leading, hasQuietControls ? -K9QuietButtonStyle.inset : 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            footer
        }
        .padding(.leading, K9Layout.cardInset + indent)
        .padding(.trailing, K9Layout.cardInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
    }

    private var controls: some View {
        HStack(alignment: .center, spacing: 8) {
            control
        }
    }

    private var labelBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Group {
                if chips.isEmpty {
                    if showsTitle || !searchQuery.isEmpty {
                        titleText
                    }
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: 8) {
                            titleText
                            ForEach(joinedChips, id: \.self) { chip in
                                SettingsChipView(chip: chip)
                                    .fixedSize()
                            }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            titleText
                            ForEach(joinedChips, id: \.self) { chip in
                                SettingsChipView(chip: chip)
                            }
                        }
                    }
                }
            }
            .opacity(isDimmed ? K9Layout.disabledOpacity : 1)
            if let detail, !detail.isEmpty {
                SettingsDetailText(text: detail)
                    .opacity(isDimmed ? K9Layout.disabledOpacity : 1)
            }
            if let error, !error.isEmpty {
                Text(error)
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(K9Hue.red.textColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var joinedChips: [SettingsChip] {
        let facts = chips.filter { $0.style == .fact && $0.help == nil && $0.symbolName == nil }
        guard facts.count > 1 else { return chips }
        return [SettingsChip(text: facts.map(\.text).joined(separator: " · "))] + chips.filter { !facts.contains($0) }
    }

    private var titleText: some View {
        HStack(alignment: .center, spacing: 6) {
            if let tone {
                Circle()
                    .fill(tone.symbolColor)
                    .k9IconSlot(7, height: 7)
                    .accessibilityHidden(true)
            }
            SettingsHighlightedText(text: title)
                .font(.k9(.body))
                .foregroundStyle(K9TextColor.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension SettingsRow where Footer == EmptyView {
    init(
        title: String,
        tone: K9StatusTone? = nil,
        detail: String? = nil,
        chips: [SettingsChip] = [],
        error: String? = nil,
        isDimmed: Bool = false,
        indent: CGFloat = 0,
        showsTitle: Bool = true,
        hasQuietControls: Bool = false,
        @ViewBuilder control: () -> Control
    ) {
        self.init(
            title: title,
            tone: tone,
            detail: detail,
            chips: chips,
            error: error,
            isDimmed: isDimmed,
            indent: indent,
            showsTitle: showsTitle,
            hasQuietControls: hasQuietControls,
            control: control,
            footer: { EmptyView() }
        )
    }
}

struct SettingsHighlightedText: View {
    let text: String
    @Environment(\.settingsSearchQuery) private var query

    var body: some View {
        if query.isEmpty {
            Text(verbatim: text)
        } else {
            Text(highlighted)
        }
    }

    private var highlighted: AttributedString {
        var attributed = AttributedString(text)
        guard let range = attributed.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return attributed
        }
        attributed[range][AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] = K9Hue.yellow.softFillColor
        return attributed
    }
}

@MainActor
private enum SettingsMarkdownCache {
    private static var storage: [String: AttributedString] = [:]

    static func attributed(for text: String) -> AttributedString? {
        if let cached = storage[text] {
            return cached
        }
        guard let parsed = try? AttributedString(
            markdown: text,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else {
            return nil
        }
        if storage.count < 128 {
            storage[text] = parsed
        }
        return parsed
    }
}

struct SettingsDetailText: View {
    let text: String

    var body: some View {
        Group {
            if text.contains("`"), let parsed = SettingsMarkdownCache.attributed(for: text) {
                Text(parsed)
            } else {
                Text(verbatim: text)
            }
        }
        .font(.k9(.caption))
        .foregroundStyle(K9TextColor.secondary)
        .lineSpacing(2)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct SettingsChipView: View {
    let chip: SettingsChip

    var body: some View {
        Group {
            switch chip.style {
            case .fact:
                K9MetaTag(text: chip.text, symbolName: chip.symbolName)
            case .badge:
                K9StatusBadge(text: chip.text, tone: chip.tone, symbolName: chip.symbolName)
            }
        }
        .help(chip.help ?? "")
    }
}

struct SettingsSwitchToggleStyle: ToggleStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule(style: .circular)
                    .fill(
                        configuration.isOn
                            ? Color.accentColor
                            : K9Surface.activeFill(colorScheme)
                    )
                    .overlay {
                        if !configuration.isOn {
                            K9SurfaceEdge(shape: Capsule(style: .circular), color: K9Surface.hairlineBorder(colorScheme))
                        }
                    }
                Circle()
                    .fill(Color.white)
                    .frame(width: 12, height: 12)
                    .padding(2)
            }
            .frame(width: 28, height: 16)
            .frame(minHeight: 20)
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : K9Layout.disabledOpacity)
            .animation(K9Motion.selectionSpring(reduceMotion: reduceMotion), value: configuration.isOn)
        }
        .buttonStyle(K9BareButtonStyle())
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) {
                configuration.label
            }
            .toggleStyle(.automatic)
        }
    }
}

struct SettingsActionButton: View {
    let title: String
    var symbolName: String? = nil
    var isQuiet: Bool = false
    var isEnabled: Bool = true
    var isLoading: Bool = false
    var disabledReason: String? = nil
    let action: () -> Void

    @Environment(\.isEnabled) private var isSurroundingEnabled

    private var isAvailable: Bool {
        isEnabled && isSurroundingEnabled
    }

    var body: some View {
        if let disabledReason, !isAvailable {
            button.help(disabledReason)
        } else {
            button
        }
    }

    @ViewBuilder
    private var button: some View {
        let base = Button(action: action) {
            K9ActionButtonLabel(title: title, symbolName: symbolName, isLoading: isLoading)
        }
        .controlSize(.small)
        .fixedSize()
        .disabled(!isEnabled || isLoading)
        if isQuiet {
            base.buttonStyle(K9QuietButtonStyle())
        } else {
            base.buttonStyle(.k9Filled)
        }
    }
}

struct SettingsPathText: View {
    let text: String

    var body: some View {
        SettingsShrinkableWidth(minWidth: 64, maxWidth: 300) {
            Text(text)
                .font(.k9(.caption, design: .monospaced))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .help(text)
    }
}

struct SettingsShrinkableWidth: Layout {
    let minWidth: CGFloat
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(childProposal(proposal)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }

    private func childProposal(_ proposal: ProposedViewSize) -> ProposedViewSize {
        let width = min(maxWidth, max(minWidth, proposal.width ?? maxWidth))
        return ProposedViewSize(width: width, height: proposal.height)
    }
}

struct SettingsStepperField: View {
    let label: String
    let value: Int
    let range: ClosedRange<Int>
    let step: Int
    let unit: String
    let alignedUnits: [String]
    let disabledReason: String?
    let onCommit: (Int) -> Void

    static let schedulingUnits = [
        String(localized: "tasks"),
        String(localized: "simulators"),
        String(localized: "min"),
        String(localized: "sec")
    ]

    @State private var text: String
    @FocusState private var isFocused: Bool

    init(
        label: String,
        value: Int,
        range: ClosedRange<Int>,
        step: Int = 1,
        unit: String,
        alignedUnits: [String] = [],
        disabledReason: String? = nil,
        onCommit: @escaping (Int) -> Void
    ) {
        self.label = label
        self.value = value
        self.range = range
        self.step = step
        self.unit = unit
        self.alignedUnits = alignedUnits
        self.disabledReason = disabledReason
        self.onCommit = onCommit
        _text = State(initialValue: String(value))
    }

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                TextField("", text: $text)
                    .accessibilityLabel(Text(label))
                    .textFieldStyle(K9FieldStyle())
                    .font(.k9(.caption))
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .focused($isFocused)
                    .onSubmit(commitText)
                    .frame(width: K9TextScale.shared.scaled(60))
                ZStack(alignment: .leading) {
                    ForEach(alignedUnits, id: \.self) { candidate in
                        Text(candidate)
                            .hidden()
                    }
                    Text(unit)
                }
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
                .fixedSize()
                .opacity(disabledReason == nil ? 1 : K9Layout.disabledOpacity)
            }

            Stepper(label, onIncrement: incrementAction, onDecrement: decrementAction)
                .labelsHidden()
        }
        .controlSize(.small)
        .k9Disabled(disabledReason)
        .onChange(of: value) { _, newValue in
            text = String(newValue)
        }
        .onChange(of: isFocused) { _, focused in
            if !focused {
                commitText()
            }
        }
        .onDisappear {
            if text != String(value) {
                commitText()
            }
        }
    }

    private var incrementAction: (() -> Void)? {
        guard value < range.upperBound else { return nil }
        return { commit(value + step) }
    }

    private var decrementAction: (() -> Void)? {
        guard value > range.lowerBound else { return nil }
        return { commit(value - step) }
    }

    private func commit(_ candidate: Int) {
        let clamped = min(range.upperBound, max(range.lowerBound, candidate))
        text = String(clamped)
        if clamped != value {
            onCommit(clamped)
        }
    }

    private func commitText() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = Int(trimmed) else {
            text = String(value)
            return
        }
        commit(parsed)
    }
}

struct SettingsRadio: View {
    let isSelected: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        ZStack {
            Circle()
                .fill(isSelected ? Color.accentColor : K9Surface.inputFill(colorScheme))
            if isSelected {
                Circle()
                    .fill(Color.white)
                    .k9IconSlot(6, height: 6)
            } else {
                Circle()
                    .strokeBorder(
                        contrast == .increased ? K9TextColor.secondary : K9Surface.strongBorder(colorScheme),
                        lineWidth: 1
                    )
            }
        }
        .k9IconSlot(15, height: 15)
        .opacity(isEnabled ? 1 : K9Layout.disabledOpacity)
    }
}

struct SettingsOptionRow<Status: View>: View {
    let isSelected: Bool
    let markName: String
    let fallbackSymbol: String
    let title: String
    let rawName: String?
    let subtitle: String
    let isSubtitleCode: Bool
    let error: String?
    let disabledReason: String?
    let onSelect: () -> Void
    let onEdit: () -> Void
    let status: (HorizontalAlignment) -> Status

    private static var radioSize: CGFloat { 15 }
    private static var badgeSize: CGFloat { 24 }
    private static var spacing: CGFloat { 10 }

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    init(
        isSelected: Bool,
        markName: String,
        fallbackSymbol: String,
        title: String,
        rawName: String?,
        subtitle: String,
        isSubtitleCode: Bool = false,
        error: String?,
        disabledReason: String?,
        onSelect: @escaping () -> Void,
        onEdit: @escaping () -> Void,
        @ViewBuilder status: @escaping (HorizontalAlignment) -> Status
    ) {
        self.isSelected = isSelected
        self.markName = markName
        self.fallbackSymbol = fallbackSymbol
        self.title = title
        self.rawName = rawName
        self.subtitle = subtitle
        self.isSubtitleCode = isSubtitleCode
        self.error = error
        self.disabledReason = disabledReason
        self.onSelect = onSelect
        self.onEdit = onEdit
        self.status = status
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: Self.spacing) {
                selectButton
                    .frame(minWidth: minimumWidth, idealWidth: minimumWidth, maxWidth: .infinity, alignment: .leading)
                status(.trailing)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
                editButton
            }
            VStack(alignment: .leading, spacing: 6) {
                selectButton
                HStack(alignment: .center, spacing: Self.spacing) {
                    status(.leading)
                    Spacer(minLength: 0)
                    editButton
                }
                .padding(.leading, stackedInset)
            }
        }
        .padding(.horizontal, K9Layout.cardInset - 4)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(
            K9RowBackground(
                isSelected: false,
                isHovered: isHovered && !isSelected && disabledReason == nil,
                colorScheme: colorScheme
            )
        )
        .padding(4)
    }

    private var stackedInset: CGFloat {
        K9TextScale.shared.scaled(Self.radioSize) + K9TextScale.shared.scaled(Self.badgeSize) + Self.spacing * 2
    }

    private var minimumWidth: CGFloat {
        stackedInset + K9TextScale.shared.scaled(160)
    }

    private var editButton: some View {
        SettingsActionButton(
            title: String(localized: "Edit…"),
            isQuiet: true,
            isEnabled: disabledReason == nil,
            disabledReason: disabledReason,
            action: onEdit
        )
        .padding(.trailing, -K9QuietButtonStyle.inset)
    }

    private var selectButton: some View {
        Button {
            if !isSelected {
                onSelect()
            }
        } label: {
            HStack(alignment: .center, spacing: Self.spacing) {
                SettingsRadio(isSelected: isSelected)
                K9HarnessBadge(name: markName, size: Self.badgeSize, fallbackSymbol: fallbackSymbol)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        SettingsHighlightedText(text: title)
                            .font(.k9(.body))
                            .foregroundStyle(K9TextColor.primary)
                            .lineLimit(1)
                        if let rawName {
                            Text(rawName)
                                .font(.k9(.meta, design: .monospaced))
                                .foregroundStyle(K9TextColor.tertiary)
                                .lineLimit(1)
                        }
                    }
                    Text(subtitle)
                        .font(.k9(.meta, design: isSubtitleCode ? .monospaced : .default))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let error, !error.isEmpty {
                        Text(error)
                            .font(.k9(.meta, weight: .medium))
                            .foregroundStyle(K9Hue.red.textColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(K9BareButtonStyle())
        .k9Disabled(disabledReason)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
    }
}

struct SettingsSimulatorRow: View {
    let simulator: SettingsSimulator
    let subtitle: String
    let isOn: Bool
    let isLeased: Bool
    let task: TaskRecord?
    let disabledReason: String?
    let error: String?
    let onToggle: (Bool) -> Void
    let onOpenTask: (TaskRecord) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: simulator.family == "ipad" ? "ipad" : "iphone")
                .font(.k9Icon(K9IconSize.standard, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
                .k9IconSlot(18)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                SettingsHighlightedText(text: simulator.name)
                    .font(.k9(.body))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(subtitle)
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let error, !error.isEmpty {
                    Text(error)
                        .font(.k9(.meta, weight: .medium))
                        .foregroundStyle(K9Hue.red.textColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isLeased {
                if let task {
                    Button {
                        onOpenTask(task)
                    } label: {
                        K9LinkTag(text: task.displayTag)
                    }
                    .buttonStyle(K9TagButtonStyle())
                    .help(String(localized: "Open Task"))
                }
                K9StatusBadge(text: String(localized: "simulator.inUse", defaultValue: "In Use"), tone: .blue)
                    .fixedSize()
            } else if isOn {
                K9StatusBadge(text: String(localized: "Ready"), tone: .green, style: .subtleDot)
                    .fixedSize()
            }

            Toggle(simulator.name, isOn: Binding(get: { isOn }, set: { onToggle($0) }))
                .labelsHidden()
                .toggleStyle(SettingsSwitchToggleStyle())
                .k9Disabled(disabledReason)
        }
        .padding(.horizontal, K9Layout.cardInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsTagList: View {
    let items: [String]
    let addTitle: String
    let placeholder: String
    let disabledReason: String?
    var lockedHelp: (Int) -> String? = { _ in nil }
    let onRemove: (Int) -> Void
    let onAdd: (String) -> Bool

    @Environment(\.colorScheme) private var colorScheme
    @State private var isAdding = false
    @State private var draft = ""
    @FocusState private var isFieldFocused: Bool

    private struct TaggedItem: Identifiable {
        let id: String
        let index: Int
        let value: String
    }

    private var taggedItems: [TaggedItem] {
        var counts: [String: Int] = [:]
        return items.enumerated().map { index, value in
            let count = counts[value, default: 0]
            counts[value] = count + 1
            return TaggedItem(id: count == 0 ? value : "\(value)#\(count)", index: index, value: value)
        }
    }

    var body: some View {
        K9FlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(taggedItems) { entry in
                tag(entry.value, index: entry.index)
            }
            if isAdding {
                addField
            } else {
                addButton
            }
        }
        .onChange(of: disabledReason) { _, reason in
            if reason != nil {
                cancelAdding()
            }
        }
    }

    private func tag(_ item: String, index: Int) -> some View {
        let lockReason = disabledReason ?? lockedHelp(index)
        return HStack(alignment: .center, spacing: 4) {
            K9AvatarView(login: item, size: 15)
                .accessibilityHidden(true)
            SettingsHighlightedText(text: item)
                .font(.k9(.meta, weight: .medium))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
            K9RowHoverButton(symbolName: "xmark", help: lockReason ?? String(localized: "Remove \(item)")) {
                onRemove(index)
            }
            .disabled(lockReason != nil)
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
    }

    private var addButton: some View {
        SettingsActionButton(
            title: addTitle,
            symbolName: "plus",
            isEnabled: disabledReason == nil,
            disabledReason: disabledReason
        ) {
            isAdding = true
        }
    }

    private var addField: some View {
        TextField(placeholder, text: $draft, prompt: Text(placeholder).foregroundStyle(K9TextColor.tertiary))
            .textFieldStyle(K9FieldStyle())
            .controlSize(.small)
            .font(.k9(.caption))
            .accessibilityLabel(addTitle)
            .focused($isFieldFocused)
            .onSubmit(submit)
            .onExitCommand(perform: cancelAdding)
            .frame(width: K9TextScale.shared.scaled(160))
            .onAppear {
                DispatchQueue.main.async {
                    isFieldFocused = true
                }
            }
            .onChange(of: isFieldFocused) { _, focused in
                if !focused, draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    isAdding = false
                }
            }
            .onDisappear(perform: cancelAdding)
    }

    private func submit() {
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            cancelAdding()
            return
        }
        guard onAdd(value) else {
            isFieldFocused = true
            return
        }
        draft = ""
        isAdding = false
    }

    private func cancelAdding() {
        draft = ""
        isAdding = false
    }
}

struct SettingsOrderedList: View {
    let items: [String]
    let candidates: [String]
    let fallbackSymbol: String
    let disabledReason: String?
    var markName: (String) -> String = { $0 }
    var warning: (String) -> String? = { _ in nil }
    let onChange: ([String]) -> Void

    @State private var dropTarget: String?

    private var isEnabled: Bool {
        disabledReason == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if items.isEmpty {
                Text("No fallbacks. Only the active one is used.")
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.tertiary)
                    .padding(.vertical, 2)
            }
            ForEach(Array(items.enumerated()), id: \.element) { index, item in
                itemRow(item, index: index)
            }
            if !candidates.isEmpty {
                Menu {
                    ForEach(candidates, id: \.self) { candidate in
                        Button {
                            onChange(items + [candidate])
                        } label: {
                            settingsHarnessMenuLabel(candidate, markName: markName(candidate))
                        }
                    }
                } label: {
                    K9ActionButtonLabel(title: String(localized: "Add Fallback"), symbolName: "plus")
                }
                .menuStyle(.button)
                .buttonStyle(.k9Filled)
                .menuIndicator(.hidden)
                .controlSize(.small)
                .fixedSize()
                .k9Disabled(disabledReason)
                .padding(.top, 4)
            }
        }
    }

    private func itemRow(_ item: String, index: Int) -> some View {
        let display = K9HarnessMark.displayTitle(for: item)
        let isTarget = dropTarget == item
        return HStack(alignment: .center, spacing: 8) {
            Image(systemName: "line.3.horizontal")
                .font(.k9Icon(K9IconSize.compact, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
                .k9IconSlot(16)
                .accessibilityHidden(true)
            Text(String(index + 1))
                .font(.k9(.meta, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.tertiary)
                .k9IconSlot(12)
            K9HarnessBadge(name: markName(item), size: 18, fallbackSymbol: fallbackSymbol)
            SettingsHighlightedText(text: display)
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
            if display.lowercased() != item.lowercased() {
                Text(item)
                    .font(.k9(.meta, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let note = warning(item) {
                Text(note)
                    .font(.k9(.meta, weight: .medium))
                    .foregroundStyle(K9Hue.amber.textColor)
                    .lineLimit(1)
            }
            K9RowHoverButton(symbolName: "xmark", help: disabledReason ?? String(localized: "Remove \(display)")) {
                remove(item)
            }
            .disabled(!isEnabled)
        }
        .padding(.trailing, 6)
        .frame(minHeight: K9TextScale.shared.scaled(30))
        .overlay {
            if isTarget {
                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .padding(.horizontal, -6)
            }
        }
        .contentShape(Rectangle())
        .draggable(item) {
            Text(display)
                .font(.k9(.caption, weight: .medium))
                .foregroundStyle(K9TextColor.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
        }
        .dropDestination(for: String.self) { dropped, _ in
            move(dropped.first, to: index)
        } isTargeted: { targeted in
            if targeted {
                dropTarget = item
            } else if dropTarget == item {
                dropTarget = nil
            }
        }
        .contextMenu {
            Button(String(localized: "Move Up")) {
                move(item, to: index - 1)
            }
            .disabled(!isEnabled || index == 0)
            Button(String(localized: "Move Down")) {
                move(item, to: index + 1)
            }
            .disabled(!isEnabled || index == items.count - 1)
            Divider()
            Button(String(localized: "Remove")) {
                remove(item)
            }
            .disabled(!isEnabled)
        }
    }

    @discardableResult
    private func move(_ name: String?, to destination: Int) -> Bool {
        guard isEnabled, let name, let source = items.firstIndex(of: name) else { return false }
        let target = max(0, min(items.count - 1, destination))
        guard source != target else { return false }
        var next = items
        next.remove(at: source)
        next.insert(name, at: target)
        onChange(next)
        return true
    }

    private func remove(_ name: String) {
        guard isEnabled else { return }
        onChange(items.filter { $0 != name })
    }
}

extension K9TerminalCursorStyle {
    var settingsTitle: String {
        switch self {
        case .block: return String(localized: "Block")
        case .bar: return String(localized: "Bar")
        case .underline: return String(localized: "Underline")
        }
    }
}

extension K9TerminalColorSource {
    var settingsTitle: String {
        switch self {
        case .rex: return String(localized: "Follow Rex")
        case .custom: return String(localized: "Custom")
        }
    }
}

struct SettingsTerminalThemeSwatch: View {
    let colors: K9TerminalColors
    var height: CGFloat = 18

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            Text(verbatim: "Aa")
                .font(.k9(.meta, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color(colors.foregroundColor))
            HStack(alignment: .center, spacing: 2) {
                ForEach(Array(colors.swatchColors.enumerated()), id: \.offset) { _, color in
                    Circle()
                        .fill(Color(color))
                        .frame(width: 4, height: 4)
                }
            }
        }
        .padding(.horizontal, 4)
        .frame(height: K9TextScale.shared.scaled(height))
        .fixedSize()
        .background(
            RoundedRectangle(cornerRadius: K9Radius.mark, style: .continuous)
                .fill(Color(colors.backgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.mark, style: .continuous)
                .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
        )
        .accessibilityHidden(true)
    }
}

struct SettingsTerminalThemePicker: View {
    let title: String
    let dark: Bool
    let selection: String
    let disabledReason: String?
    let onSelect: (String) -> Void

    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            HStack(alignment: .center, spacing: 6) {
                SettingsTerminalThemeSwatch(
                    colors: K9TerminalThemes.resolvedColors(named: selection, dark: dark),
                    height: 16
                )
                Text(selection)
                    .font(.k9(.caption, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: K9TextScale.shared.scaled(180), alignment: .leading)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.k9Icon(K9IconSize.mini, weight: .semibold))
                    .foregroundStyle(K9TextColor.tertiary)
            }
        }
        .buttonStyle(.k9Filled)
        .controlSize(.small)
        .fixedSize()
        .k9Disabled(disabledReason)
        .accessibilityLabel(title)
        .accessibilityValue(selection)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            SettingsTerminalThemeList(
                title: title,
                dark: dark,
                selection: selection,
                onSelect: { name in
                    isPresented = false
                    if name != selection {
                        onSelect(name)
                    }
                },
                onDismiss: { isPresented = false }
            )
            .focusEffectDisabled()
        }
    }
}

struct SettingsTerminalThemeList: View {
    let title: String
    let dark: Bool
    let selection: String
    let onSelect: (String) -> Void
    let onDismiss: () -> Void

    @State private var query = ""
    @State private var baseChoices: [K9TerminalThemeChoice]
    @State private var hasScrolledToSelection = false
    @FocusState private var isSearchFocused: Bool

    init(
        title: String,
        dark: Bool,
        selection: String,
        onSelect: @escaping (String) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.title = title
        self.dark = dark
        self.selection = selection
        self.onSelect = onSelect
        self.onDismiss = onDismiss
        _baseChoices = State(initialValue: K9TerminalThemes.builtInChoices(dark: dark))
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var choices: [K9TerminalThemeChoice] {
        guard !trimmedQuery.isEmpty else { return baseChoices }
        return baseChoices.filter { $0.name.localizedCaseInsensitiveContains(trimmedQuery) }
    }

    var body: some View {
        let visible = choices
        VStack(alignment: .leading, spacing: 8) {
            K9PopoverMenuSectionHeader(title: title)
            searchField(visible)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(visible) { choice in
                            K9PopoverMenuRow(title: choice.name, isSelected: choice.name == selection) {
                                SettingsTerminalThemeSwatch(colors: choice.colors)
                            } action: {
                                onSelect(choice.name)
                            }
                        }
                    }
                }
                .frame(height: 320)
                .overlay {
                    if visible.isEmpty {
                        K9EmptyState(
                            symbolName: "magnifyingglass",
                            title: String(localized: "No Matching Themes"),
                            message: String(localized: "No theme has “\(trimmedQuery)” in its name.")
                        ) {
                            Button("Reset Filters") {
                                query = ""
                                isSearchFocused = true
                            }
                        }
                    }
                }
                .task(id: dark) {
                    var list = await K9TerminalThemes.loadChoices(dark: dark)
                    if !list.contains(where: { $0.name == selection }), let current = K9TerminalThemes.choice(named: selection) {
                        list.insert(current, at: 0)
                    }
                    guard !Task.isCancelled else { return }
                    baseChoices = list
                    if !hasScrolledToSelection {
                        hasScrolledToSelection = true
                        DispatchQueue.main.async {
                            proxy.scrollTo(selection, anchor: .center)
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(width: 290)
        .onAppear {
            DispatchQueue.main.async {
                isSearchFocused = true
            }
        }
    }

    private func searchField(_ visible: [K9TerminalThemeChoice]) -> some View {
        K9SearchField(
            prompt: String(localized: "Search themes"),
            text: $query,
            isFocused: $isSearchFocused,
            onLeave: onDismiss
        )
        .onSubmit {
            if !trimmedQuery.isEmpty, let first = visible.first {
                onSelect(first.name)
            }
        }
    }
}
