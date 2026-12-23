import SwiftUI

struct AgentMemoryCardView: View {
    private enum Pause {
        case model
        case budget
        case limit
    }

    let store: K9Store
    let report: AgentMemoryReport
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isExpanded = false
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
        K9CollapsibleSectionCard(
            title: String(localized: "Agent Memory"),
            symbolName: "brain",
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: { isExpanded.toggle() }
        ) {
            if report.enabled {
                if pause != nil {
                    K9MetaTag(text: String(localized: "Learning Paused"), hue: .amber)
                } else if lastBatch?.error != nil {
                    K9MetaTag(text: String(localized: "Last Update Failed"), hue: .amber)
                }
                K9MetaTag(text: String(localized: "\(String(count(.active))) in use"))
                K9MetaTag(text: String(localized: "\(String(count(.watch))) watched"))
            } else {
                K9MetaTag(text: String(localized: "Off"))
            }
        } content: {
            VStack(alignment: .leading, spacing: 14) {
                intro
                ForEach(report.projects) { project in
                    projectSection(project)
                }
            }
            .padding(14)
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("K9 learns these notes on its own, from what you say and from commands that failed, and gives them to later agent runs. They are in English because agents read them.")
            if !report.enabled {
                Text("Agent memory is off, so runs do not get these notes. Turn it on in Settings › General.")
                    .foregroundStyle(K9Hue.amber.textColor)
            } else if pause == .model {
                Text("\(store.agentModelMissingText). K9 learns nothing new until that changes. You can fix it in Settings › API Providers.")
                    .foregroundStyle(K9Hue.amber.textColor)
                    .help(store.agentModelMissingHelp)
            } else if pause == .budget {
                Text("K9 is keeping the rest of this month's budget on the K9 Agent's provider for other work, so it learns nothing new for now. Learning goes on when there is room again, next month at the latest, or when you raise the budget in Settings › API Providers.")
                    .foregroundStyle(K9Hue.amber.textColor)
            } else if pause == .limit {
                Text("Learning has reached today's spending limit and goes on tomorrow. You can raise the limit in Settings › General.")
                    .foregroundStyle(K9Hue.amber.textColor)
            }
            if !report.enabled || pause != nil {
                SettingsLinkButton(title: String(localized: "Open Settings"), symbolName: K9Tab.settings.symbolName) {
                    store.openSettings(at: pause == .model || pause == .budget ? .section(.providers) : .card(.memory))
                }
            }
            if let lastBatch {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Text("Last updated \(K9Formatter.formatAge(lastBatch.createdAt, relativeTo: context.date)) ago")
                        .foregroundStyle(K9TextColor.tertiary)
                }
                if let error = lastBatch.error {
                    Text(verbatim: error)
                        .foregroundStyle(K9Hue.amber.textColor)
                        .textSelection(.enabled)
                }
            } else {
                Text("Nothing learned yet.")
                    .foregroundStyle(K9TextColor.tertiary)
            }
        }
        .font(.k9(.caption))
        .foregroundStyle(K9TextColor.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func projectSection(_ project: AgentMemoryProject) -> some View {
        if report.projects.count > 1, project.hasNotes {
            Text(verbatim: project.name)
                .font(.k9(.body, weight: .semibold))
        }
        entryGroup(report.enabled ? String(localized: "In Use") : String(localized: "Kept, Not in Use"), project.entries(.active))
        entryGroup(String(localized: "Watched, Not Given to Agents Yet"), project.entries(.watch))
    }

    @ViewBuilder
    private func entryGroup(_ title: String, _ entries: [AgentMemoryEntry]) -> some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: title)
                    .font(.k9(.meta, weight: .semibold))
                    .foregroundStyle(K9TextColor.secondary)
                ForEach(entries) { entry in
                    AgentMemoryRow(
                        entry: entry,
                        showsRepository: store.hasMultipleRepos,
                        isOpen: openEntryIds.contains(entry.id)
                    ) {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            openEntryIds.formSymmetricDifference([entry.id])
                        }
                    }
                }
            }
        }
    }
}

private struct AgentMemoryRow: View {
    private static let evidenceLimit = 5

    let entry: AgentMemoryEntry
    let showsRepository: Bool
    let isOpen: Bool
    let onToggle: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onToggle) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.k9Icon(9.5, weight: .semibold))
                        .foregroundStyle(K9TextColor.tertiary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .frame(width: 12, height: 17)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: entry.text)
                            .font(.k9(.body))
                            .foregroundStyle(Color.primary)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        K9FlowLayout(spacing: 6, lineSpacing: 4) {
                            K9MetaTag(text: entry.topic)
                            if entry.source == .maintainer {
                                K9MetaTag(text: String(localized: "Your Words"), hue: .blue)
                            }
                            if showsRepository {
                                K9MetaTag(text: entry.repoKey ?? String(localized: "All Repositories"))
                            }
                            K9MetaTag(text: String(localized: "Seen \(String(entry.evidence.count))×"))
                            if entry.shown > 0 {
                                K9MetaTag(text: String(localized: "Given to \(entry.shown) runs"))
                            }
                            if entry.recurred > 0 {
                                K9MetaTag(
                                    text: String(localized: "Failed again in \(entry.recurred) runs"),
                                    hue: .amber
                                )
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isOpen ? String(localized: "Expanded") : String(localized: "Collapsed"))

            if isOpen {
                details
                    .padding(.leading, 20)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !entry.hold.isEmpty {
                Text(verbatim: entry.hold)
                    .font(.k9(.caption))
                    .foregroundStyle(K9Hue.amber.textColor)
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
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: [K9Formatter.formatStamp(item.at), item.taskId].compactMap(\.self).joined(separator: " · "))
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.tertiary)
                    Text(verbatim: item.text)
                        .font(.k9(.meta, design: .monospaced))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(3)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
}
