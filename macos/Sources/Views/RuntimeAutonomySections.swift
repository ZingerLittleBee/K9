import SwiftUI

struct AutonomyPolicyCardView: View {
    @Bindable var store: K9Store
    @Environment(\.colorScheme) private var colorScheme

    private var config: AutonomyConfig {
        store.autonomyConfig
    }

    private var isDisabled: Bool {
        !store.connectionState.isConnected || store.isUpdatingAutonomy
    }

    private var verifierHarnessLabel: String {
        if config.verifierHarness.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return String(localized: "Auto (Opposite Harness)")
        }
        return K9HarnessMark.displayTitle(for: config.verifierHarness)
    }

    var body: some View {
        K9SectionCard(title: String(localized: "Autonomy Policy"), symbolName: "slider.horizontal.below.square.filled.and.square") {
            HStack(alignment: .center, spacing: 8) {
                K9StatusBadge(
                    text: config.defaultLevel.displayLabel,
                    tone: config.defaultLevel.tone,
                    symbolName: config.defaultLevel.symbolName
                )
                Menu {
                    ForEach(AutonomyLevel.allCases) { level in
                        Button {
                            Task {
                                await store.updateAutonomyConfig([
                                    "default_level": .string(level.rawValue)
                                ])
                            }
                        } label: {
                            if config.defaultLevel == level {
                                Label(level.displayLabel, systemImage: "checkmark")
                            } else {
                                Text(level.displayLabel)
                            }
                        }
                    }
                } label: {
                    Text(String(localized: "Default Level"))
                }
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .fixedSize()
                .disabled(isDisabled)
            }
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                policyToggleRow(
                    title: String(localized: "Auto-Fix CI & Merge Conflicts"),
                    subtitle: String(localized: "Automatically rebase conflicts and repair failing CI checks in babysit or autopilot mode."),
                    isOn: Binding(
                        get: { config.autoFixCiAndConflicts },
                        set: { value in
                            Task { await store.updateAutonomyConfig(["auto_fix_ci_and_conflicts": .bool(value)]) }
                        }
                    )
                )
                Divider().padding(.leading, 14)

                policyToggleRow(
                    title: String(localized: "Auto-Triage Review Threads"),
                    subtitle: String(localized: "Automatically evaluate Bugbot and human review threads and dispatch fixes or replies."),
                    isOn: Binding(
                        get: { config.autoTriageReviewThreads },
                        set: { value in
                            Task { await store.updateAutonomyConfig(["auto_triage_review_threads": .bool(value)]) }
                        }
                    )
                )
                Divider().padding(.leading, 14)

                policyToggleRow(
                    title: String(localized: "Auto-Advance Reproduced Issues"),
                    subtitle: String(localized: "Automatically move reproduced bug issues into implementation without manual approval."),
                    isOn: Binding(
                        get: { config.autoAdvanceReproducedIssue },
                        set: { value in
                            Task { await store.updateAutonomyConfig(["auto_advance_reproduced_issue": .bool(value)]) }
                        }
                    )
                )
                Divider().padding(.leading, 14)

                policyToggleRow(
                    title: String(localized: "Auto-Verify After QA"),
                    subtitle: String(localized: "Automatically dispatch an independent verifier harness after PR or local QA, or an issue fix, finishes."),
                    isOn: Binding(
                        get: { config.autoVerifyAfterQA },
                        set: { value in
                            Task { await store.updateAutonomyConfig(["auto_verify_after_qa": .bool(value)]) }
                        }
                    )
                )
                Divider().padding(.leading, 14)

                policyToggleRow(
                    title: String(localized: "Auto-Interrogate Medium/High Risk"),
                    subtitle: String(localized: "Automatically run adversarial interrogate on medium or high risk PRs after verification passes; low risk stays manual."),
                    isOn: Binding(
                        get: { config.autoInterrogateHighRisk },
                        set: { value in
                            Task { await store.updateAutonomyConfig(["auto_interrogate_high_risk": .bool(value)]) }
                        }
                    )
                )
                Divider().padding(.leading, 14)

                policyToggleRow(
                    title: String(localized: "Auto-Fix Quality Gate Findings"),
                    subtitle: String(localized: "Clean flagged comments before verification, then send verifier failures and reproduced interrogate findings back to the agent, up to 2 rounds."),
                    isOn: Binding(
                        get: { config.autoFixGateFindings },
                        set: { value in
                            Task { await store.updateAutonomyConfig(["auto_fix_gate_findings": .bool(value)]) }
                        }
                    )
                )
                Divider().padding(.leading, 14)

                policyToggleRow(
                    title: String(localized: "Auto-Ship After Gates"),
                    subtitle: String(localized: "Once verification passes and no interrogate finding remains, push local fix commits to the PR, or open the PR for an issue fix."),
                    isOn: Binding(
                        get: { config.autoShipAfterGates },
                        set: { value in
                            Task { await store.updateAutonomyConfig(["auto_ship_after_gates": .bool(value)]) }
                        }
                    )
                )
                Divider().padding(.leading, 14)

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Require Independent Verifier"))
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(String(localized: "Run a separate verifier harness (Author != Verifier) before marking a PR ready to land."))
                            .font(.system(size: 11))
                            .foregroundStyle(K9TextColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Menu {
                        Button {
                            Task { await store.updateAutonomyConfig(["verifier_harness": .string("")]) }
                        } label: {
                            if config.verifierHarness.isEmpty {
                                Label(String(localized: "Auto (Opposite Harness)"), systemImage: "checkmark")
                            } else {
                                Text(String(localized: "Auto (Opposite Harness)"))
                            }
                        }
                        Divider()
                        ForEach(store.snapshot?.availableEngines ?? [], id: \.self) { engine in
                            Button {
                                Task { await store.updateAutonomyConfig(["verifier_harness": .string(engine)]) }
                            } label: {
                                if config.verifierHarness == engine {
                                    Label(K9HarnessMark.displayTitle(for: engine), systemImage: "checkmark")
                                } else {
                                    Text(K9HarnessMark.displayTitle(for: engine))
                                }
                            }
                        }
                    } label: {
                        Text(verifierHarnessLabel)
                            .font(.system(size: 11, weight: .medium))
                    }
                    .menuStyle(.borderedButton)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(isDisabled)

                    Toggle("", isOn: Binding(
                        get: { config.requireIndependentVerifier },
                        set: { value in
                            Task { await store.updateAutonomyConfig(["require_independent_verifier": .bool(value)]) }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(isDisabled)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider().padding(.leading, 14)

                policyToggleRow(
                    title: String(localized: "Auto-Restack Child PRs"),
                    subtitle: String(localized: "Automatically cascade restack onto child PRs after a parent PR updates or merges."),
                    isOn: Binding(
                        get: { config.autoRestackChildren },
                        set: { value in
                            Task { await store.updateAutonomyConfig(["auto_restack_children": .bool(value)]) }
                        }
                    )
                )
            }
        }
    }

    private func policyToggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(isDisabled)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct DiskAuditCardView: View {
    @Bindable var store: K9Store
    @Environment(\.colorScheme) private var colorScheme
    @State private var showSafeItems = false

    private var report: DiskAuditReport? {
        store.diskAuditReport
    }

    var body: some View {
        K9SectionCard(title: String(localized: "Worktree & Simulator Disk Audit"), symbolName: "internaldrive") {
            HStack(alignment: .center, spacing: 8) {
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
                        columns: [
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10)
                        ],
                        spacing: 10
                    ) {
                        bucketTile(bucket: .activeTask, count: report.worktreeCount(for: .activeTask))
                        bucketTile(bucket: .holdWip, count: report.worktreeCount(for: .holdWip))
                        bucketTile(bucket: .holdOpenPr, count: report.worktreeCount(for: .holdOpenPr))
                        bucketTile(bucket: .safe, count: report.safeCleanItemsCount())
                    }

                    HStack(alignment: .center, spacing: 12) {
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
                                        name: item.branch ?? URL(fileURLWithPath: item.path).lastPathComponent,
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
            HStack(alignment: .center, spacing: 8) {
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
                    HStack(alignment: .center, spacing: 8) {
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
                        Spacer(minLength: 4)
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
                                    HStack(alignment: .center, spacing: 6) {
                                        K9StatusBadge(text: lesson.confidenceLabel, tone: lesson.confidenceTone)
                                        K9MetaTag(text: lesson.tierLabel, symbolName: "shield")
                                        K9MetaTag(text: "x\(String(lesson.occurrences))", monospaced: true)
                                        Text(lesson.title)
                                            .font(.system(size: 12, weight: .semibold))
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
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
