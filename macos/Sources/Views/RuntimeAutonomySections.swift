import SwiftUI

struct DiskAuditCardView: View {
    @Bindable var store: K9Store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showSafeItems = false
    @State private var asksToCleanUp = false
    @State private var cardWidth: CGFloat = 760

    private var report: DiskAuditReport? {
        store.diskAuditReport
    }

    private var gridColumns: [GridItem] {
        let count = cardWidth >= 640 ? 4 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 8), count: count)
    }

    private var cleanUpDisabledReason: String? {
        if let reason = store.offlineReason {
            return reason
        }
        guard let report else {
            return String(localized: "Scan the disk first.")
        }
        return report.safeCleanItemsCount() == 0 ? String(localized: "Nothing is safe to clean up.") : nil
    }

    var body: some View {
        K9SectionCard(title: String(localized: "Worktree & Simulator Disk Audit"), symbolName: "internaldrive") {
            K9FlowLayout(spacing: 8, lineSpacing: 6) {
                if let report {
                    K9MetaTag(text: String(localized: "\(K9Formatter.formatBytes(report.reclaimableBytes)) reclaimable"))
                }

                Button {
                    Task { await store.auditDisk() }
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Scan Disk"),
                        symbolName: "arrow.clockwise",
                        isLoading: store.isAuditingDisk
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .k9Disabled(store.offlineReason, when: store.isAuditingDisk || store.isCleaningDisk)

                Button(role: .destructive) {
                    asksToCleanUp = true
                } label: {
                    K9ActionButtonLabel(
                        title: String(localized: "Clean Up Disk…"),
                        symbolName: "trash",
                        isLoading: store.isCleaningDisk
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .k9Disabled(cleanUpDisabledReason, when: store.isAuditingDisk || store.isCleaningDisk)
            }
        } content: {
            if let report {
                reportContent(report)
                    .padding(K9Layout.cardInset)
            } else if store.isAuditingDisk {
                K9LoadingRow(message: String(localized: "Scanning the disk…"))
                    .padding(K9Layout.cardInset)
            } else {
                K9EmptyRow(String(localized: "Scan the disk to see how much space worktrees, simulators and Xcode's DerivedData take, and what is safe to clean up."))
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if abs(width - cardWidth) >= 1 {
                cardWidth = width
            }
        }
        .confirmationDialog(
            String(localized: "Clean Up \(K9Formatter.formatBytes(report?.reclaimableBytes ?? 0))?"),
            isPresented: $asksToCleanUp,
            presenting: report
        ) { _ in
            Button(String(localized: "Clean Up"), role: .destructive) {
                Task { await store.cleanDisk() }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: { report in
            Text(cleanUpMessage(report))
        }
    }

    private func cleanUpMessage(_ report: DiskAuditReport) -> String {
        let worktrees = report.worktreeCount(for: .safe)
        let simulators = report.simulators.filter { $0.bucket == .safe }.count
        let folders = report.derivedData.filter { $0.bucket == .safe }.count
        return String(localized: "K9 deletes merged and orphaned worktrees (\(String(worktrees))), unavailable simulators (\(String(simulators))) and unused DerivedData folders (\(String(folders))). Branches and commits stay.")
    }

    private func reportContent(_ report: DiskAuditReport) -> some View {
        let repoErrors = (report.repos ?? []).compactMap { repo -> String? in
            guard let error = repo.error, !error.isEmpty else { return nil }
            return "\(store.repositoryName(forKey: repo.key)): \(error)"
        }
        let safeItemsCount = report.safeCleanItemsCount()

        return VStack(alignment: .leading, spacing: 14) {
            if !repoErrors.isEmpty {
                K9Callout(
                    hue: .red,
                    symbolName: "exclamationmark.triangle.fill",
                    title: String(localized: "Couldn't scan some repositories"),
                    message: repoErrors.joined(separator: "\n")
                )
            }

            if let cleanup = store.lastDiskCleanupResult, !cleanup.errors.isEmpty {
                K9Callout(
                    hue: .red,
                    symbolName: "exclamationmark.triangle.fill",
                    title: String(localized: "Couldn't clean up everything"),
                    message: cleanup.errors.joined(separator: "\n")
                )
            }

            LazyVGrid(columns: gridColumns, spacing: 8) {
                tile(WorktreeSafetyBucket.activeTask.displayLabel, value: String(report.worktreeCount(for: .activeTask)))
                tile(WorktreeSafetyBucket.holdWip.displayLabel, value: String(report.worktreeCount(for: .holdWip)))
                tile(WorktreeSafetyBucket.holdOpenPr.displayLabel, value: String(report.worktreeCount(for: .holdOpenPr)))
                tile(WorktreeSafetyBucket.safe.displayLabel, value: String(safeItemsCount))
            }

            LazyVGrid(columns: gridColumns, spacing: 8) {
                tile(
                    String(localized: "Worktrees"),
                    value: K9Formatter.formatBytes(report.worktreesTotalBytes),
                    detail: String(localized: "\(report.worktrees.count) folders")
                )
                tile(
                    String(localized: "Simulators"),
                    value: K9Formatter.formatBytes(report.coreSimulatorTotalBytes),
                    detail: String(localized: "\(report.simulators.count) devices")
                )
                tile(
                    String(localized: "DerivedData"),
                    value: K9Formatter.formatBytes(report.derivedDataTotalBytes),
                    detail: String(localized: "\(report.derivedData.count) folders")
                )
                tile(
                    String(localized: "Reclaimable"),
                    value: K9Formatter.formatBytes(report.reclaimableBytes),
                    detail: String(localized: "\(safeItemsCount) safe items")
                )
            }

            if let cleanup = store.lastDiskCleanupResult {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.k9Icon(K9IconSize.compact, weight: .medium))
                        .foregroundStyle(K9Hue.green.symbolColor)
                        .k9IconSlot(14, height: 14)
                        .accessibilityHidden(true)
                    Text(
                        String(
                            localized: "Last cleanup reclaimed \(K9Formatter.formatBytes(cleanup.reclaimedBytes)) (\(String(cleanup.removedWorktrees.count)) worktrees, \(String(cleanup.removedSimulatorUdids.count)) simulators, \(String(cleanup.removedDerivedData.count)) DerivedData)."
                        )
                    )
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                }
            }

            if safeItemsCount > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    K9DisclosureButton(
                        title: String(localized: "Safe to Clean (\(String(safeItemsCount)))"),
                        isExpanded: showSafeItems
                    ) {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            showSafeItems.toggle()
                        }
                    }
                    if showSafeItems {
                        safeItemsList(report)
                            .transition(.opacity)
                    }
                }
            }
        }
    }

    private func safeItemsList(_ report: DiskAuditReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(report.worktrees.filter { $0.bucket == .safe }) { item in
                auditItemRow(
                    category: String(localized: "Worktree"),
                    name: item.branch ?? URL(fileURLWithPath: item.path).lastPathComponent,
                    isMonospaced: true,
                    detail: worktreeDetail(item, report: report),
                    bytes: item.sizeBytes
                )
            }
            ForEach(report.simulators.filter { $0.bucket == .safe }) { item in
                auditItemRow(
                    category: String(localized: "Simulator"),
                    name: "\(item.name) (\(K9Formatter.simulatorRuntime(item.runtime)))",
                    isMonospaced: false,
                    detail: item.reason,
                    bytes: item.sizeBytes
                )
            }
            ForEach(report.derivedData.filter { $0.bucket == .safe }) { item in
                auditItemRow(
                    category: String(localized: "DerivedData"),
                    name: item.name,
                    isMonospaced: true,
                    detail: item.reason,
                    bytes: item.sizeBytes
                )
            }
        }
    }

    private func worktreeDetail(_ item: WorktreeAuditItem, report: DiskAuditReport) -> String {
        guard (report.repos?.count ?? 0) > 1, let repoKey = item.repoKey, !repoKey.isEmpty else {
            return item.reason
        }
        return "\(store.repositoryName(forKey: repoKey)) · \(item.reason)"
    }

    private func tile(_ label: String, value: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.k9(.meta, weight: .semibold))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
            Text(value)
                .font(.k9(.title, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.primary)
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
            }
        }
        .padding(K9Layout.wellInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .k9WellSurface()
        .accessibilityElement(children: .combine)
    }

    private func auditItemRow(
        category: String,
        name: String,
        isMonospaced: Bool,
        detail: String,
        bytes: Int64
    ) -> some View {
        HStack(alignment: .center, spacing: 8) {
            K9MetaTag(text: category)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.k9(.caption, weight: .medium, design: isMonospaced ? .monospaced : .default))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .help(detail)
            }
            Spacer(minLength: 6)
            Text(K9Formatter.formatBytes(bytes))
                .font(.k9(.meta))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(K9Layout.wellInset)
        .k9WellSurface()
    }
}
