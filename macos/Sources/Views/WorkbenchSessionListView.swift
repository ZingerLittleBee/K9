import SwiftUI

private enum WorkbenchSessionGroup: Int, CaseIterable, Identifiable {
    case today
    case yesterday
    case week
    case earlier

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .today: return String(localized: "Today")
        case .yesterday: return String(localized: "Yesterday")
        case .week: return String(localized: "Previous 7 Days")
        case .earlier: return String(localized: "Earlier")
        }
    }

    static func of(_ iso: String, now: Date = Date()) -> WorkbenchSessionGroup {
        guard let date = K9Formatter.parseISO(iso) else { return .earlier }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return .today }
        if calendar.isDateInYesterday(date) { return .yesterday }
        if let weekAgo = calendar.date(byAdding: .day, value: -7, to: now), date >= weekAgo { return .week }
        return .earlier
    }
}

struct WorkbenchSessionListView: View {
    @Bindable var store: K9Store

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var filterNamespace
    @State private var hoveredRowId: String?
    @State private var searchText = ""
    @FocusState private var isSearchFocused: Bool

    private static let newConversationId = "workbench-new"

    private var isWindowKey: Bool {
        controlActiveState == .key || controlActiveState == .active
    }

    private var filteredSessions: [WorkbenchSessionSummary] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.visibleWorkbenchSessions }
        return store.visibleWorkbenchSessions.filter { session in
            session.title.localizedCaseInsensitiveContains(query)
                || (session.preview?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(K9Surface.columnSeam(colorScheme))
                .frame(height: 0.5)
            list
        }
        .background(K9Surface.listBackground(colorScheme))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            newConversationButton
            searchField
            HStack(spacing: 4) {
                filterPill(archived: false)
                filterPill(archived: true)
            }
            .frame(height: 26, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var newConversationButton: some View {
        let isSelected = store.selectedWorkbenchSessionId == nil && !store.showsArchivedWorkbenchSessions
        let isHovered = hoveredRowId == Self.newConversationId

        return Button {
            startNewConversation()
        } label: {
            HStack(alignment: .center, spacing: 7) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: K9IconSize.compact, weight: .semibold))
                    .foregroundStyle(K9Hue.purple.symbolColor)
                    .frame(width: 14, height: 14, alignment: .center)
                Text(String(localized: "New Conversation"))
                    .font(K9Type.bodyMedium)
                Spacer(minLength: 0)
                Text(verbatim: "⇧⌘N")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(K9TextColor.tertiary)
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                    .fill(
                        isSelected
                            ? K9Surface.sidebarSelectedFill(colorScheme)
                            : (isHovered ? K9Surface.sidebarHoverFill(colorScheme) : K9Surface.inputFill(colorScheme))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                    .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            setHovered(Self.newConversationId, hovering)
        }
        .help(String(localized: "Start a new conversation (⇧⌘N)"))
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
            TextField(String(localized: "Search conversations"), text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($isSearchFocused)
                .onExitCommand {
                    searchText = ""
                    isSearchFocused = false
                }
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(K9TextColor.tertiary)
                }
                .buttonStyle(.plain)
                .help(String(localized: "Clear search"))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                .strokeBorder(isSearchFocused ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
        )
    }

    private func filterPill(archived: Bool) -> some View {
        let isActive = store.showsArchivedWorkbenchSessions == archived
        let count = store.workbenchSessionCount(archived: archived)
        let title = archived ? String(localized: "Archived") : String(localized: "Conversations")

        return Button {
            withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
                store.showsArchivedWorkbenchSessions = archived
            }
        } label: {
            HStack(alignment: .center, spacing: 3.5) {
                Text(title)
                    .font(isActive ? K9Type.captionSemibold : K9Type.caption)
                if count > 0 {
                    Text(String(count))
                        .font(K9Type.micro)
                        .monospacedDigit()
                        .foregroundStyle(isActive ? K9TextColor.secondary : K9TextColor.tertiary)
                }
            }
            .frame(minHeight: 16)
            .foregroundStyle(isActive ? Color.primary : K9TextColor.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background {
                ZStack {
                    Capsule()
                        .fill(K9Surface.subtleFill(colorScheme))
                    if isActive {
                        Capsule()
                            .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10))
                            .overlay(
                                Capsule()
                                    .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
                            )
                            .matchedGeometryEffect(id: "activeWorkbenchFilter", in: filterNamespace)
                    }
                }
            }
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.96))
    }

    @ViewBuilder
    private var list: some View {
        let sessions = filteredSessions
        if sessions.isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2, pinnedViews: [.sectionHeaders]) {
                    ForEach(WorkbenchSessionGroup.allCases) { group in
                        let members = sessions.filter { WorkbenchSessionGroup.of($0.updatedAt) == group }
                        if !members.isEmpty {
                            Section {
                                ForEach(members) { session in
                                    sessionRow(session)
                                }
                            } header: {
                                Text(group.title)
                                    .font(K9Type.captionSemibold)
                                    .foregroundStyle(K9TextColor.tertiary)
                                    .padding(.horizontal, 10)
                                    .padding(.top, 8)
                                    .padding(.bottom, 4)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(K9Surface.listBackground(colorScheme))
                            }
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
            }
        }
    }

    private var emptyState: some View {
        let searching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let symbol = searching ? "magnifyingglass" : (store.showsArchivedWorkbenchSessions ? "archivebox" : "bubble.left.and.text.bubble.right")
        let message: String = {
            if searching {
                return String(localized: "No conversations match your search.")
            }
            return store.showsArchivedWorkbenchSessions
                ? String(localized: "Archived conversations show up here.")
                : String(localized: "No conversations yet. Start one with New Conversation.")
        }()

        return VStack(spacing: 8) {
            Spacer()
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(K9TextColor.tertiary)
            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(K9TextColor.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sessionRow(_ session: WorkbenchSessionSummary) -> some View {
        let isSelected = store.selectedWorkbenchSessionId == session.id
        let isHovered = hoveredRowId == session.id
        let isUnread = store.unreadWorkbenchSessionIds.contains(session.id)
        let preview = session.preview.flatMap { $0 == session.title ? nil : $0 }
        let projectTag = projectName(for: session)

        return Button {
            store.selectedWorkbenchSessionId = session.id
            store.closeWorkbenchSubConversation()
        } label: {
            HStack(alignment: .top, spacing: 8) {
                leadingIndicator(session, isUnread: isUnread)
                    .frame(width: 12, height: 17, alignment: .center)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(session.title)
                            .font(.system(size: 12.5, weight: isUnread ? .semibold : .medium))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 4)
                        Text(WorkbenchFormat.listStamp(session.updatedAt))
                            .font(.system(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(isUnread ? Color.accentColor : K9TextColor.tertiary)
                            .opacity(isHovered ? 0 : 1)
                    }
                    if session.busy {
                        HStack(spacing: 4) {
                            if let toolName = session.activity?.toolName, session.activity?.phase == "tool" {
                                Image(systemName: WorkbenchFormat.toolSymbol(toolName))
                                    .font(.system(size: 9.5, weight: .semibold))
                            }
                            Text(WorkbenchFormat.activityLabel(session.activity))
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(K9Hue.purple.textColor)
                    } else if let preview {
                        Text(preview)
                            .font(.system(size: 11.5))
                            .foregroundStyle(K9TextColor.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    if let projectTag {
                        K9MetaTag(text: projectTag)
                    }
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                    .fill(
                        isSelected
                            ? (isWindowKey ? K9Surface.sidebarSelectedFill(colorScheme) : K9Surface.subtleFill(colorScheme))
                            : (isHovered ? K9Surface.sidebarHoverFill(colorScheme) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                    .strokeBorder(
                        isSelected && isWindowKey ? K9Surface.strongBorder(colorScheme) : Color.clear,
                        lineWidth: 0.5
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if isHovered {
                rowQuickAction(session)
                    .padding(.top, 5)
                    .padding(.trailing, 6)
                    .transition(.opacity)
            }
        }
        .onHover { hovering in
            setHovered(session.id, hovering)
        }
        .contextMenu {
            Button(String(localized: "Rename")) {
                store.showsArchivedWorkbenchSessions = session.isArchived
                store.selectedWorkbenchSessionId = session.id
                store.closeWorkbenchSubConversation()
                store.renamingWorkbenchSessionId = session.id
            }
            .disabled(session.isArchived)
            Divider()
            if session.isArchived {
                Button(String(localized: "Restore")) {
                    Task { await store.setWorkbenchSessionArchived(session.id, archived: false) }
                }
            } else {
                Button(String(localized: "Archive")) {
                    Task { await store.setWorkbenchSessionArchived(session.id, archived: true) }
                }
                .disabled(session.busy)
            }
        }
        .accessibilityLabel(accessibilityLabel(session, isUnread: isUnread))
    }

    @ViewBuilder
    private func leadingIndicator(_ session: WorkbenchSessionSummary, isUnread: Bool) -> some View {
        if session.busy {
            ProgressView()
                .controlSize(.mini)
                .scaleEffect(0.75)
        } else if isUnread {
            Circle()
                .fill(Color.accentColor)
                .frame(width: 7, height: 7)
        } else if session.isArchived {
            Image(systemName: "archivebox")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
        } else {
            Image(systemName: "bubble.left")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary.opacity(0.8))
        }
    }

    private func rowQuickAction(_ session: WorkbenchSessionSummary) -> some View {
        Button {
            Task { await store.setWorkbenchSessionArchived(session.id, archived: !session.isArchived) }
        } label: {
            Image(systemName: session.isArchived ? "tray.and.arrow.up" : "archivebox")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .frame(width: 22, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(K9Surface.hoverFill(colorScheme))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(session.busy || !store.connectionState.isConnected)
        .help(session.isArchived ? String(localized: "Restore") : String(localized: "Archive"))
    }

    private func projectName(for session: WorkbenchSessionSummary) -> String? {
        guard store.showsProjectSwitcher, store.projectScopeId == nil, let id = session.projectId else { return nil }
        return store.projects.first(where: { $0.id == id })?.name
    }

    private func accessibilityLabel(_ session: WorkbenchSessionSummary, isUnread: Bool) -> String {
        var parts = [session.title]
        if let projectTag = projectName(for: session) {
            parts.append(projectTag)
        }
        if session.busy {
            parts.append(WorkbenchFormat.activityLabel(session.activity))
        } else if isUnread {
            parts.append(String(localized: "New reply"))
        }
        parts.append(WorkbenchFormat.listStamp(session.updatedAt))
        return parts.joined(separator: "、")
    }

    private func startNewConversation() {
        withAnimation(K9Motion.selectionSpring(reduceMotion: reduceMotion)) {
            store.startWorkbenchConversation()
        }
    }

    private func setHovered(_ id: String, _ hovering: Bool) {
        withAnimation(K9Motion.hoverEase) {
            if hovering {
                hoveredRowId = id
            } else if hoveredRowId == id {
                hoveredRowId = nil
            }
        }
    }
}
