import SwiftUI

struct DiskAuditCardView: View {
    @Bindable var store: K9Store
    @Environment(\.colorScheme) private var colorScheme
    @State private var showSafeItems = false
    @State private var cardWidth: CGFloat = 760

    private var report: DiskAuditReport? {
        store.diskAuditReport
    }

    private var gridColumns: [GridItem] {
        let count = cardWidth >= 640 ? 4 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 10), count: count)
    }

    var body: some View {
        K9SectionCard(title: String(localized: "Worktree & Simulator Disk Audit"), symbolName: "internaldrive") {
            K9FlowLayout(spacing: 8, lineSpacing: 6) {
                if let report {
                    K9MetaTag(
                        text: String(localized: "\(K9Formatter.formatBytes(report.reclaimableBytes)) reclaimable"),
                        hue: report.reclaimableBytes > 0 ? .green : nil
                    )
                }

                Button {
                    Task { await store.auditDisk() }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Scan Disk"),
                        symbolName: "magnifyingglass",
                        iconSize: 10.5,
                        fontSize: 11.5,
                        weight: .semibold,
                        isLoading: store.isAuditingDisk
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(!store.connectionState.isConnected || store.isAuditingDisk || store.isCleaningDisk)

                Button {
                    Task { await store.cleanDisk() }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Safe Clean"),
                        symbolName: "sparkles.rectangle.stack",
                        iconSize: 10.5,
                        fontSize: 11.5,
                        weight: .semibold,
                        isLoading: store.isCleaningDisk
                    )
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(
                    !store.connectionState.isConnected
                        || store.isAuditingDisk
                        || store.isCleaningDisk
                        || (report?.safeCleanItemsCount() ?? 0) == 0
                )
                .help(String(localized: "Remove only merged/orphan worktrees, unavailable simulators, and orphan DerivedData marked Safe to Clean"))
            }
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                if let report {
                    LazyVGrid(
                        columns: gridColumns,
                        spacing: 10
                    ) {
                        bucketTile(bucket: .activeTask, count: report.worktreeCount(for: .activeTask))
                        bucketTile(bucket: .holdWip, count: report.worktreeCount(for: .holdWip))
                        bucketTile(bucket: .holdOpenPr, count: report.worktreeCount(for: .holdOpenPr))
                        bucketTile(bucket: .safe, count: report.safeCleanItemsCount())
                    }

                    LazyVGrid(
                        columns: gridColumns,
                        spacing: 10
                    ) {
                        sizeSummaryChip(
                            label: String(localized: "Worktrees"),
                            value: K9Formatter.formatBytes(report.worktreesTotalBytes),
                            detail: String(localized: "\(String(report.worktrees.count)) dirs")
                        )
                        sizeSummaryChip(
                            label: String(localized: "CoreSimulator"),
                            value: K9Formatter.formatBytes(report.coreSimulatorTotalBytes),
                            detail: String(localized: "\(String(report.simulators.count)) devices")
                        )
                        sizeSummaryChip(
                            label: String(localized: "DerivedData"),
                            value: K9Formatter.formatBytes(report.derivedDataTotalBytes),
                            detail: String(localized: "\(String(report.derivedData.count)) folders")
                        )
                        sizeSummaryChip(
                            label: String(localized: "Reclaimable"),
                            value: K9Formatter.formatBytes(report.reclaimableBytes),
                            detail: String(localized: "\(String(report.safeCleanItemsCount())) safe items"),
                            highlight: report.reclaimableBytes > 0
                        )
                    }

                    let repoErrors = (report.repos ?? []).filter { !($0.error ?? "").isEmpty }
                    if !repoErrors.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(repoErrors, id: \.key) { repo in
                                Text(verbatim: "\(repo.key): \(repo.error ?? "")")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(K9Hue.amber.textColor)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }

                    if let cleanup = store.lastDiskCleanupResult {
                        HStack(alignment: .center, spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(K9Hue.green.symbolColor)
                            Text(
                                String(
                                    localized: "Last cleanup reclaimed \(K9Formatter.formatBytes(cleanup.reclaimedBytes)) (\(String(cleanup.removedWorktrees.count)) worktrees, \(String(cleanup.removedSimulatorUdids.count)) simulators, \(String(cleanup.removedDerivedData.count)) DerivedData)."
                                )
                            )
                            .font(.system(size: 11.5))
                            .foregroundStyle(K9TextColor.secondary)
                        }
                    }

                    if report.safeCleanItemsCount() > 0 {
                        DisclosureGroup(isExpanded: $showSafeItems) {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(report.worktrees.filter { $0.bucket == .safe }) { item in
                                    auditItemRow(
                                        category: String(localized: "Worktree Dir"),
                                        name: worktreeRowName(item, report: report),
                                        reason: item.reason,
                                        bytes: item.sizeBytes
                                    )
                                }
                                ForEach(report.simulators.filter { $0.bucket == .safe }) { item in
                                    auditItemRow(
                                        category: String(localized: "Simulator"),
                                        name: "\(item.name) (\(item.runtime))",
                                        reason: item.reason,
                                        bytes: item.sizeBytes
                                    )
                                }
                                ForEach(report.derivedData.filter { $0.bucket == .safe }) { item in
                                    auditItemRow(
                                        category: String(localized: "DerivedData"),
                                        name: item.name,
                                        reason: item.reason,
                                        bytes: item.sizeBytes
                                    )
                                }
                            }
                            .padding(.top, 6)
                        } label: {
                            Text(String(localized: "Inspect \(String(report.safeCleanItemsCount())) safe-to-clean items"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(K9TextColor.secondary)
                        }
                    }
                } else {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "internaldrive")
                            .font(.system(size: 15))
                            .foregroundStyle(K9TextColor.tertiary)
                        Text(String(localized: "Scan local Git worktrees, CoreSimulator devices, and Xcode DerivedData into safety buckets before reclaiming disk space."))
                            .font(.system(size: 12))
                            .foregroundStyle(K9TextColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(14)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if abs(width - cardWidth) >= 1 {
                cardWidth = width
            }
        }
    }

    private func bucketTile(bucket: WorktreeSafetyBucket, count: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(bucket.displayLabel)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(String(count))
                    .font(.system(size: 18, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(count > 0 ? bucket.tone.textColor : K9TextColor.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
    }

    private func sizeSummaryChip(label: String, value: String, detail: String, highlight: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(highlight ? K9Hue.green.textColor : Color.primary)
            Text(detail)
                .font(.system(size: 10.5))
                .foregroundStyle(K9TextColor.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
    }

    private func worktreeRowName(_ item: WorktreeAuditItem, report: DiskAuditReport) -> String {
        let name = item.branch ?? URL(fileURLWithPath: item.path).lastPathComponent
        if (report.repos?.count ?? 0) > 1, let repoKey = item.repoKey, !repoKey.isEmpty {
            return "\(repoKey) · \(name)"
        }
        return name
    }

    private func auditItemRow(category: String, name: String, reason: String, bytes: Int64) -> some View {
        HStack(alignment: .center, spacing: 8) {
            K9MetaTag(text: category)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(reason)
                    .font(.system(size: 10.5))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(K9Formatter.formatBytes(bytes))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(K9TextColor.secondary)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
    }
}

struct ReflectLessonsCardView: View {
    @Bindable var store: K9Store
    @Environment(\.colorScheme) private var colorScheme

    private var report: ReflectReport? {
        store.reflectReport
    }

    var body: some View {
        K9SectionCard(title: String(localized: "Lessons Distillation (Reflect)"), symbolName: "brain.head.profile") {
            K9FlowLayout(spacing: 8, lineSpacing: 6) {
                if let report {
                    K9MetaTag(
                        text: String(localized: "\(String(report.summary.totalLessons)) lessons · \(String(report.tasksAnalyzed)) tasks"),
                        monospaced: true
                    )
                }

                Button {
                    Task { await store.runReflect() }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Run Reflect"),
                        symbolName: "sparkles",
                        iconSize: 10.5,
                        fontSize: 11.5,
                        weight: .semibold,
                        isLoading: store.isRunningReflect
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .disabled(!store.connectionState.isConnected || store.isRunningReflect)
            }
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                if let report {
                    K9AdaptiveRow(alignment: .center, horizontalSpacing: 8, verticalSpacing: 6) {
                        K9FlowLayout(spacing: 8, lineSpacing: 6) {
                            K9StatusBadge(
                                text: String(localized: "Strong: \(String(report.summary.strongCount))"),
                                tone: report.summary.strongCount > 0 ? .red : .gray
                            )
                            K9StatusBadge(
                                text: String(localized: "Recurring: \(String(report.summary.recurringCount))"),
                                tone: report.summary.recurringCount > 0 ? .amber : .gray
                            )
                            K9StatusBadge(
                                text: String(localized: "Candidate: \(String(report.summary.candidateCount))"),
                                tone: report.summary.candidateCount > 0 ? .blue : .gray
                            )
                        }
                    } trailing: {
                        Text(String(localized: "\(String(report.decisionRowsAnalyzed)) decision rows"))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(K9TextColor.tertiary)
                    }

                    if report.lessons.isEmpty {
                        Text(String(localized: "No recurring failure patterns clustered yet. Run more tasks or trigger Reflect after new runs."))
                            .font(.system(size: 12))
                            .foregroundStyle(K9TextColor.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(report.lessons.prefix(8)) { lesson in
                                VStack(alignment: .leading, spacing: 5) {
                                    K9FlowLayout(spacing: 6, lineSpacing: 4) {
                                        K9StatusBadge(text: lesson.confidenceLabel, tone: lesson.confidenceTone)
                                        K9MetaTag(text: lesson.tierLabel, symbolName: "shield")
                                        K9MetaTag(text: "x\(String(lesson.occurrences))", monospaced: true)
                                        Text(lesson.title)
                                            .font(.system(size: 12, weight: .semibold))
                                            .lineLimit(2)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    if !lesson.summary.isEmpty {
                                        Text(lesson.summary)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(K9TextColor.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    if !lesson.recommendedFix.isEmpty {
                                        Text(String(localized: "Recommended: \(lesson.recommendedFix)"))
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(.primary.opacity(0.88))
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(K9Surface.subtleFill(colorScheme))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
                                )
                            }
                        }
                    }
                } else {
                    Text(String(localized: "Distill recurring failures, CI retries, and review findings into actionable architecture, CI invariant, or test lessons."))
                        .font(.system(size: 12))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
        }
        .task {
            if store.reflectReport == nil && store.connectionState.isConnected {
                await store.loadReflectLessons()
            }
        }
    }
}
