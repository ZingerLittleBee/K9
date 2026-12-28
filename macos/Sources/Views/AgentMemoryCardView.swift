import SwiftUI

struct AgentMemoryLoadErrorCallout: View {
    let store: K9Store
    let message: String

    var body: some View {
        K9Callout(hue: .red, symbolName: "exclamationmark.triangle.fill", message: message) {
            Button {
                Task { await store.loadAgentMemory() }
            } label: {
                K9ActionButtonLabel(title: String(localized: "Retry"), symbolName: "arrow.clockwise")
            }
            .buttonStyle(.k9Filled)
            .controlSize(.small)
            .k9Disabled(store.offlineReason)
        }
    }
}

struct AgentMemoryCardView: View {
    private enum Pause {
        case model
        case budget
        case limit
    }

    let store: K9Store
    let report: AgentMemoryReport
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @K9StoredExpansion("k9.runtime.agentMemoryExpanded") private var isExpanded = false
    @State private var openEntryIds: Set<Int> = []

    private func count(_ status: AgentMemoryEntry.Status) -> Int {
        report.projects.reduce(0) { $0 + $1.entries(status).count }
    }

    private var lastBatch: AgentMemoryBatch? {
        report.projects.flatMap(\.batches).filter { $0.stopped != true }.max { $0.createdAt < $1.createdAt }
    }

    private var pause: Pause? {
        switch report.waiting?.reason {
        case "model": return store.workbench.provider == nil ? .model : nil
        case "budget": return .budget
        case "limit": return .limit
        default: return nil
        }
    }

    var body: some View {
        K9CollapsibleSection(
            title: String(localized: "Agent Memory"),
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: { isExpanded.toggle() }
        ) {
            if report.enabled {
                if let pause {
                    K9StatusBadge(
                        text: String(localized: "Learning Paused"),
                        tone: pause == .model ? .amber : .gray
                    )
                } else if lastBatch?.error != nil {
                    K9StatusBadge(
                        text: String(localized: "Last Update Failed"),
                        tone: .red,
                        symbolName: "xmark.circle.fill"
                    )
                }
                K9MetaTag(text: [
                    String(localized: "\(String(count(.active))) in use"),
                    String(localized: "\(String(count(.watch))) watched")
                ].joined(separator: " · "))
            } else {
                K9StatusBadge(text: String(localized: "Off"), tone: .gray)
            }
        } content: {
            VStack(alignment: .leading, spacing: K9Layout.sectionGap) {
                if let loadError = store.agentMemoryLoadError {
                    AgentMemoryLoadErrorCallout(store: store, message: loadError)
                }
                stateCallout
                if let error = lastBatch?.error {
                    K9Callout(
                        hue: .red,
                        symbolName: "exclamationmark.triangle.fill",
                        title: String(localized: "Couldn't update agent memory"),
                        message: error
                    )
                }
                intro
                ForEach(report.projects) { project in
                    projectSection(project)
                }
            }
            .padding(K9Layout.cardInset)
        }
    }

    @ViewBuilder
    private var stateCallout: some View {
        if !report.enabled {
            K9Callout(
                hue: nil,
                symbolName: "info.circle",
                message: String(localized: "Agent memory is off, so runs do not get these notes. Turn it on in Settings › General.")
            ) {
                settingsButton(.card(.memory))
            }
        } else if pause == .model {
            K9Callout(
                hue: .amber,
                symbolName: "exclamationmark.triangle.fill",
                message: String(localized: "\(store.agentModelMissingText). K9 learns nothing new until that changes. You can fix it in Settings › API Providers.")
            ) {
                settingsButton(.section(.providers))
            }
            .help(store.agentModelMissingHelp)
        } else if pause == .budget {
            K9Callout(
                hue: nil,
                symbolName: "info.circle",
                message: String(localized: "K9 is keeping the rest of this month's budget on the K9 Agent's provider for other work, so it learns nothing new for now. Learning goes on when there is room again, next month at the latest, or when you raise the budget in Settings › API Providers.")
            ) {
                settingsButton(.section(.providers))
            }
        } else if pause == .limit {
            K9Callout(
                hue: nil,
                symbolName: "info.circle",
                message: String(localized: "Learning has reached today's spending limit and goes on tomorrow. You can raise the limit in Settings › General.")
            ) {
                settingsButton(.card(.memory))
            }
        }
    }

    private func settingsButton(_ target: SettingsScrollTarget) -> some View {
        Button {
            store.openSettings(at: target)
        } label: {
            K9ActionButtonLabel(title: String(localized: "Open Settings"), symbolName: K9Tab.settings.symbolName)
        }
        .buttonStyle(.k9Filled)
        .controlSize(.small)
        .fixedSize(horizontal: true, vertical: false)
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("K9 learns these notes on its own, from what you say and from commands that failed, and gives them to later agent runs. They are in English because agents read them.")
                .foregroundStyle(K9TextColor.secondary)
            if let lastBatch {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text("Last updated \(K9Formatter.formatAge(lastBatch.createdAt, relativeTo: context.date)) ago")
                        .foregroundStyle(K9TextColor.tertiary)
                }
            }
            if !report.projects.contains(where: \.hasNotes) {
                Text("Notes show up here once K9 has learned something.")
                    .foregroundStyle(K9TextColor.tertiary)
            }
        }
        .font(.k9(.caption))
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func projectSection(_ project: AgentMemoryProject) -> some View {
        entryGroup(
            report.enabled ? String(localized: "In Use") : String(localized: "Kept, Not in Use"),
            project,
            project.entries(.active)
        )
        entryGroup(
            String(localized: "Watched, Not Given to Agents Yet"),
            project,
            project.entries(.watch)
        )
    }

    @ViewBuilder
    private func entryGroup(_ title: String, _ project: AgentMemoryProject, _ entries: [AgentMemoryEntry]) -> some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: report.projects.count > 1 ? "\(project.name) · \(title)" : title)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 2)
                ForEach(entries) { entry in
                    if entry.id != entries.first?.id {
                        K9RowDivider()
                            .padding(.horizontal, -K9Layout.cardInset)
                    }
                    AgentMemoryRow(
                        entry: entry,
                        repositoryLabel: repositoryLabel(for: entry),
                        isOpen: openEntryIds.contains(entry.id),
                        displayNumber: { store.displayNumber(of: $0) }
                    ) {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            openEntryIds.formSymmetricDifference([entry.id])
                        }
                    }
                }
            }
        }
    }

    private func repositoryLabel(for entry: AgentMemoryEntry) -> String? {
        guard store.hasMultipleRepos else { return nil }
        return entry.repoKey.map { store.repositoryName(forKey: $0) } ?? String(localized: "All Repositories")
    }
}

private struct AgentMemoryRow: View {
    private static let evidenceLimit = 5

    let entry: AgentMemoryEntry
    let repositoryLabel: String?
    let isOpen: Bool
    let displayNumber: (String) -> String
    let onToggle: () -> Void
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onToggle) {
                HStack(alignment: .top, spacing: 8) {
                    K9DisclosureChevron(isExpanded: isOpen, isHighlighted: isHovered)
                        .frame(height: K9TextScale.shared.scaled(17))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: entry.text)
                            .font(.k9(.body))
                            .foregroundStyle(K9TextColor.primary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        K9FlowLayout(spacing: K9Layout.factGap, lineSpacing: 4) {
                            K9MetaTag(text: facts)
                            if entry.recurred > 0 {
                                K9MetaTag(
                                    text: String(localized: "Failed again in \(entry.recurred) runs"),
                                    hue: .red
                                )
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                withAnimation(K9Motion.hoverEase) {
                    isHovered = hovering
                }
            }
            .accessibilityValue(isOpen ? String(localized: "Expanded") : String(localized: "Collapsed"))

            if isOpen {
                details
                    .padding(.leading, K9TextScale.shared.scaled(12) + 8)
            }
        }
        .padding(.vertical, K9Layout.wellInset)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var facts: String {
        [
            entry.topic,
            entry.source == .maintainer ? String(localized: "Your Words") : nil,
            repositoryLabel,
            String(localized: "Seen \(String(entry.evidence.count))×"),
            entry.shown > 0 ? String(localized: "Given to \(entry.shown) runs") : nil
        ]
        .compactMap(\.self)
        .joined(separator: " · ")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !entry.hold.isEmpty {
                Text("Held back: \(entry.hold)")
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
            }
            if !entry.detail.isEmpty {
                Text(verbatim: entry.detail)
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
            }
            Text("Where It Comes From")
                .font(.k9(.meta, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
            ForEach(Array(entry.evidence.suffix(Self.evidenceLimit).enumerated()), id: \.offset) { _, item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: [K9Formatter.formatStamp(item.at), item.taskId.map(displayNumber)].compactMap(\.self).joined(separator: " · "))
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.tertiary)
                    Text(verbatim: item.text)
                        .font(.k9(.meta, design: entry.source == .episode ? .monospaced : .default))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(3)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
}
