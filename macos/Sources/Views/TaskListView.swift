import SwiftUI

struct TaskListView: View {
    @Bindable var store: K9Store
    var onEnqueueTap: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            listHeader
            Divider()
            listBody
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var listHeader: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text(store.selectedTab.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .tracking(-0.15)
                Spacer()
                K9MetaTag(text: "\(displayedCount) \(displayedCount == 1 ? "item" : "items")")
                if store.selectedTab == .prs || store.selectedTab == .issues {
                    Button(action: onEnqueueTap) {
                        Image(systemName: "plus")
                            .font(.system(size: 11.5, weight: .semibold))
                            .frame(width: 22, height: 22)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Enqueue PR or Issue (⌘N)")
                }
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.tertiary)
                TextField("Filter by #number, title, author...", text: $store.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                if !store.searchQuery.isEmpty {
                    Button {
                        store.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.5), lineWidth: 0.5)
            )

            if store.selectedTab == .prs || store.selectedTab == .issues {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(K9FilterMode.allCases) { mode in
                            filterPill(mode)
                        }
                    }
                }
            } else if store.selectedTab == .inbox {
                HStack(spacing: 6) {
                    K9MetaTag(
                        text: "\(store.decisionCount) Decisions",
                        symbolName: "diamond.fill",
                        tint: store.decisionCount > 0 ? Color(nsColor: .systemPurple) : nil
                    )
                    K9MetaTag(
                        text: "\(store.pendingDraftCount) Drafts",
                        symbolName: "doc.text",
                        tint: store.pendingDraftCount > 0 ? Color(nsColor: .systemOrange) : nil
                    )
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func filterPill(_ mode: K9FilterMode) -> some View {
        let isActive = store.filterMode == mode
        let count = filterCount(mode)

        return Button {
            store.filterMode = mode
        } label: {
            HStack(spacing: 4) {
                Text(mode.title)
                    .font(.system(size: 11, weight: isActive ? .semibold : .medium))
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .opacity(isActive ? 0.9 : 0.7)
                }
            }
            .foregroundStyle(isActive ? Color.white : Color.secondary)
            .padding(.horizontal, 8.5)
            .padding(.vertical, 3.5)
            .background(
                Capsule()
                    .fill(isActive ? Color.accentColor : Color.primary.opacity(0.06))
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var listBody: some View {
        if store.selectedTab == .inbox {
            let items = store.inboxItems
            if items.isEmpty {
                emptyStateView(
                    symbolName: "tray",
                    title: "Inbox Clear",
                    subtitle: "No maintainer decisions or pending GitHub drafts right now."
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(items) { item in
                            inboxRow(item)
                        }
                    }
                    .padding(6)
                }
            }
        } else {
            let tasks = currentTasks
            if tasks.isEmpty {
                emptyStateView(
                    symbolName: store.selectedTab.symbolName,
                    title: store.searchQuery.isEmpty ? "No Tasks in \(store.filterMode.title)" : "No Matching Tasks",
                    subtitle: store.searchQuery.isEmpty
                        ? "Try switching filter pills or enqueue a new PR or Issue."
                        : "Clear the search query or switch filters to see more items."
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(tasks) { task in
                            taskRow(task)
                        }
                    }
                    .padding(6)
                }
            }
        }
    }

    private func taskRow(_ task: TaskRecord) -> some View {
        let isSelected = store.selectedTaskId == task.id && store.selectedDraftId == nil
        let pendingDrafts = store.drafts(for: task.id)
        let statusLabel: String = {
            if task.status == .awaitingInput {
                return "INPUT!"
            }
            if task.status == .running && task.clampedProgress > 0 {
                return "\(task.clampedProgress)%"
            }
            return task.status.shortLabel
        }()

        return Button {
            store.selectTask(task.id)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: task.status.symbolName)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.white : task.status.tone.foregroundColor)
                        Text("\(task.kind.shortLabel) #\(task.number)")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.92) : Color.secondary)
                    }

                    Spacer(minLength: 6)

                    K9StatusBadge(
                        text: statusLabel,
                        tone: task.status.tone,
                        inverted: isSelected
                    )
                }

                Text(task.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 6) {
                    Text("@\(task.author) · \(task.relativeUpdatedAge)")
                        .font(.system(size: 11))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if !task.fixes.isEmpty {
                        rowMiniPill(
                            text: "+\(task.fixes.count)",
                            symbol: "wrench.and.screwdriver",
                            color: Color(nsColor: .systemPurple),
                            inverted: isSelected
                        )
                    }

                    if task.screenshotCount > 0 {
                        rowMiniPill(
                            text: "\(task.screenshotCount)",
                            symbol: "photo",
                            color: Color(nsColor: .systemBlue),
                            inverted: isSelected
                        )
                    }

                    if task.needsDevice {
                        rowMiniPill(
                            text: "Dev",
                            symbol: "iphone",
                            color: Color(nsColor: .systemOrange),
                            inverted: isSelected
                        )
                    }

                    if !pendingDrafts.isEmpty {
                        rowMiniPill(
                            text: "Draft",
                            symbol: "doc.text",
                            color: Color(nsColor: .systemOrange),
                            inverted: isSelected
                        )
                    }
                }

                if task.isRunningInRex {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(isSelected ? Color.white.opacity(0.24) : Color.primary.opacity(0.08))
                            Capsule()
                                .fill(
                                    isSelected
                                        ? Color.white
                                        : (task.status == .awaitingInput ? Color(nsColor: .systemOrange) : Color.accentColor)
                                )
                                .frame(width: max(6, geo.size.width * CGFloat(task.clampedProgress) / 100.0))
                        }
                    }
                    .frame(height: 3.5)
                    .padding(.top, 1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(isSelected ? Color.accentColor : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func inboxRow(_ item: K9InboxItem) -> some View {
        let isSelected: Bool = {
            switch item {
            case .decision(let task):
                return store.selectedDraftId == nil && store.selectedTaskId == task.id
            case .draft(let draft, _):
                return store.selectedDraftId == draft.id
            }
        }()

        return Button {
            store.selectInboxItem(item)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                switch item {
                case .decision(let task):
                    HStack(spacing: 6) {
                        Image(systemName: "diamond.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.white : Color(nsColor: .systemPurple))
                        Text("\(task.kind.shortLabel) #\(task.number)")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.9) : Color.secondary)
                        Spacer()
                        K9StatusBadge(text: "Decision", tone: .purple, inverted: isSelected)
                    }
                    Text(task.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text("@\(task.author) · \(task.relativeUpdatedAge)")
                        .font(.system(size: 11))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)

                case .draft(let draft, let relatedTask):
                    HStack(spacing: 6) {
                        Image(systemName: "doc.text.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.white : Color(nsColor: .systemOrange))
                        Text("Draft #\(draft.id) · \(draft.targetLabel)")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isSelected ? Color.white.opacity(0.9) : Color.secondary)
                        Spacer()
                        K9StatusBadge(text: draft.kind.rawValue, tone: .amber, inverted: isSelected)
                    }
                    Text(relatedTask?.title ?? draft.body)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(isSelected ? Color.white : Color.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(draft.body.replacingOccurrences(of: "\n", with: " "))
                        .font(.system(size: 11))
                        .foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(isSelected ? Color.accentColor : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func rowMiniPill(text: String, symbol: String, color: Color, inverted: Bool) -> some View {
        HStack(spacing: 2.5) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .semibold))
            Text(text)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .foregroundStyle(inverted ? Color.white.opacity(0.92) : color)
        .padding(.horizontal, 5)
        .padding(.vertical, 1.5)
        .background(
            Capsule()
                .fill(inverted ? Color.white.opacity(0.2) : color.opacity(0.13))
        )
    }

    private func emptyStateView(symbolName: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: symbolName)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(subtitle)
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
            if !store.searchQuery.isEmpty || store.filterMode != .active {
                Button("Reset Filters") {
                    store.searchQuery = ""
                    store.filterMode = .active
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 4)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var currentTasks: [TaskRecord] {
        switch store.selectedTab {
        case .prs:
            return store.filteredPRTasks
        case .issues:
            return store.filteredIssueTasks
        case .inbox, .runtime:
            return []
        }
    }

    private var displayedCount: Int {
        store.selectedTab == .inbox ? store.inboxItems.count : currentTasks.count
    }

    private func filterCount(_ mode: K9FilterMode) -> Int {
        let base = store.selectedTab == .prs
            ? store.tasks.filter { $0.kind == .pr }
            : store.tasks.filter { $0.kind != .pr }
        return base.filter { mode.matches($0) }.count
    }
}
