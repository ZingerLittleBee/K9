import SwiftUI

struct InspectorView: View {
    @Bindable var store: K9Store
    var onOpenLightbox: (ScreenshotLightboxContext) -> Void
    var onRequestPublishDraft: (DraftRecord) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showDetailsMarkdown: Bool = false
    @State private var isLiveRexButtonHovered: Bool = false

    var body: some View {
        Group {
            if let selection = store.inspectorSelection {
                switch selection {
                case .task(let task):
                    taskInspector(task: task, focusedDraft: nil)
                case .draft(let draft, let relatedTask):
                    if let relatedTask {
                        taskInspector(task: relatedTask, focusedDraft: draft)
                    } else {
                        standaloneDraftInspector(draft: draft)
                    }
                }
            } else {
                emptyInspector
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func taskInspector(task: TaskRecord, focusedDraft: DraftRecord?) -> some View {
        let artifacts = store.artifacts(for: task.id)
        let runResult = artifacts.runResult
        let simulator = store.simulator(for: task.simulatorUdid)
        let fixes = mergedFixes(task: task, runResult: runResult)
        let checks = runResult?.checks ?? []
        let taskDrafts = mergedDrafts(taskId: task.id, focusedDraft: focusedDraft)
        let effectiveSummary = nonEmpty(task.summary) ?? nonEmpty(runResult?.summary)
        let needsDevice = task.needsDevice || (runResult?.needsPhysicalDevice == true)

        return VStack(spacing: 0) {
            inspectorSubHeader(task: task, simulator: simulator)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    heroSection(
                        task: task,
                        simulator: simulator,
                        summary: effectiveSummary
                    )

                    if task.isRunningInRex || (task.clampedProgress > 0 && task.status != .needsDecision) {
                        progressCard(task: task, artifacts: artifacts)
                    }

                    if task.status == .awaitingInput {
                        awaitingInputCallout(task: task)
                    }

                    if task.status == .needsDecision {
                        decisionCallout(task: task)
                    }

                    if needsDevice {
                        physicalDeviceBanner(task: task)
                    }

                    ForEach(taskDrafts) { draft in
                        draftCard(draft: draft, task: task, highlighted: focusedDraft?.id == draft.id)
                    }

                    VStack(spacing: 0) {
                        if store.liveRexMode {
                            liveRexConsoleCard(task: task)
                                .transition(
                                    reduceMotion
                                        ? .opacity
                                        : .asymmetric(
                                            insertion: .move(edge: .top).combined(with: .opacity),
                                            removal: .opacity
                                        )
                                )
                        }
                    }
                    .clipped()
                    .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: store.liveRexMode)

                    if !artifacts.screenshots.isEmpty {
                        screenshotGalleryCard(
                            task: task,
                            screenshots: artifacts.screenshots,
                            checks: checks,
                            simulatorName: simulator?.name
                        )
                    }

                    if !fixes.isEmpty {
                        fixesAppliedCard(fixes: fixes)
                    }

                    if !checks.isEmpty {
                        checksChecklistCard(
                            task: task,
                            checks: checks,
                            screenshots: artifacts.screenshots,
                            simulatorName: simulator?.name
                        )
                    }

                    if let markdown = nonEmpty(runResult?.detailsMarkdown) {
                        detailsMarkdownCard(markdown: markdown)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .id(task.id)

            Divider()
            bottomActionBar(task: task, artifacts: artifacts)
        }
    }

    private func standaloneDraftInspector(draft: DraftRecord) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(shortRepoName)
                    .font(.system(size: 12, weight: .semibold))
                Text("/")
                    .foregroundStyle(.tertiary)
                Text("Draft #\(String(draft.id))")
                    .font(.system(size: 12, weight: .semibold))
                K9MetaTag(text: draft.targetLabel, monospaced: true)
                Spacer()
            }
            .padding(.horizontal, 18)
            .frame(height: 44)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    draftCard(draft: draft, task: nil, highlighted: true)
                }
                .padding(20)
            }
        }
    }

    private func inspectorSubHeader(task: TaskRecord, simulator: SimulatorLease?) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Text(shortRepoName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("/")
                    .foregroundStyle(.tertiary)
                Text("\(task.isPR ? "PR" : "Issue") #\(String(task.number))")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary)

                if let branch = nonEmpty(task.branchName) {
                    K9MetaTag(text: branch, symbolName: "arrow.branch", monospaced: true)
                }

                if let engine = nonEmpty(task.engine) {
                    K9MetaTag(text: engine, symbolName: "cpu")
                }
            }
            .lineLimit(1)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                if let simName = simulator?.name {
                    K9MetaTag(
                        text: simName.replacingOccurrences(of: "Heeler ", with: ""),
                        symbolName: "iphone"
                    )
                    .help("\(simName) (\(simulator?.udid ?? ""))")
                } else if let udid = nonEmpty(task.simulatorUdid) {
                    K9MetaTag(text: String(udid.prefix(8)), symbolName: "iphone", monospaced: true)
                }

                Button {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        store.toggleLiveRexMode()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "terminal")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("Live Rex")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(store.liveRexMode ? Color.white : Color.primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(
                                store.liveRexMode
                                    ? Color.accentColor
                                    : (isLiveRexButtonHovered ? Color.primary.opacity(0.11) : Color.primary.opacity(0.07))
                            )
                    )
                }
                .buttonStyle(K9PressableStyle())
                .onHover { hovering in
                    withAnimation(K9Motion.hoverEase) {
                        isLiveRexButtonHovered = hovering
                    }
                }
                .help("Toggle Live Rex Output Pane (⌘L)")
            }
        }
        .padding(.horizontal, 18)
        .frame(height: 44)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    private func heroSection(task: TaskRecord, simulator: SimulatorLease?, summary: String?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                K9StatusBadge(
                    text: task.status.displayLabel,
                    tone: task.status.tone,
                    symbolName: task.status.symbolName
                )
                K9MetaTag(text: "@\(task.author)", symbolName: "person")
                if let sha = task.shortSha {
                    K9MetaTag(text: sha, symbolName: "number", monospaced: true)
                }
                if let rexLabel = nonEmpty(task.rexSessionLabel) {
                    K9MetaTag(text: rexLabel, symbolName: "terminal", monospaced: true)
                }
                if let worktree = nonEmpty(task.worktreePath) {
                    Button {
                        store.revealWorktreeInFinder(for: task)
                    } label: {
                        K9MetaTag(
                            text: URL(fileURLWithPath: worktree).lastPathComponent,
                            symbolName: "folder",
                            monospaced: true
                        )
                    }
                    .buttonStyle(K9PressableStyle())
                    .help("Reveal worktree in Finder: \(worktree)")
                }
                Spacer(minLength: 4)
                Text("Updated \(task.relativeUpdatedAge)")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            Text(task.title)
                .font(.system(size: 17, weight: .bold))
                .tracking(-0.25)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            if let summary {
                Text(summary)
                    .font(.system(size: 12.5))
                    .lineSpacing(3)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor).opacity(0.55), lineWidth: 0.5)
                    )
            }
        }
    }

    private func progressCard(task: TaskRecord, artifacts: TaskArtifacts) -> some View {
        let accent: Color = {
            if task.status == .awaitingInput {
                return Color(nsColor: .systemOrange)
            }
            if task.status.isReadyLike {
                return Color(nsColor: .systemGreen)
            }
            return Color.accentColor
        }()
        let shotCount = max(task.screenshotCount, artifacts.screenshots.count)

        return K9SectionCard(title: "Execution Progress", symbolName: "gauge.with.dots.needle.67percent") {
            HStack(spacing: 8) {
                if shotCount > 0 {
                    K9MetaTag(text: "\(shotCount) \(shotCount == 1 ? "shot" : "shots")", symbolName: "photo")
                }
                Text("\(task.clampedProgress)%")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(accent)
            }
        } content: {
            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(accent)
                            .frame(width: max(8, geo.size.width * CGFloat(task.clampedProgress) / 100.0))
                            .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: task.clampedProgress)
                    }
                }
                .frame(height: 6)

                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        if let step = nonEmpty(task.progressStep) {
                            Text(step)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.primary)
                        }
                        if let activity = nonEmpty(task.liveActivity) {
                            Text(activity)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .textSelection(.enabled)
                        }
                    }
                    Spacer()
                    Text("Activity \(task.relativeActivityAge)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(13)
        }
    }

    private func awaitingInputCallout(task: TaskRecord) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color(nsColor: .systemOrange))
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 5) {
                Text("Action Needed in Rex")
                    .font(.system(size: 12.5, weight: .bold))
                Text(
                    nonEmpty(task.liveActivity)
                        ?? "The active Rex session is paused waiting for interactive confirmation or folder trust."
                )
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

                HStack(spacing: 8) {
                    if let label = nonEmpty(task.rexSessionLabel) {
                        K9MetaTag(text: "rex session: \(label)", symbolName: "terminal", monospaced: true)
                    }
                    Button {
                        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                            store.setLiveRexMode(true)
                        }
                        Task { await store.fetchLiveRexCapture(for: task.id) }
                    } label: {
                        Label("Inspect Live Output", systemImage: "terminal")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 4)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemOrange).opacity(0.13))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemOrange).opacity(0.35), lineWidth: 0.75)
        )
    }

    private func decisionCallout(task: TaskRecord) -> some View {
        let engineLabel = store.snapshot?.activeEngine ?? "Rex"

        return HStack(alignment: .top, spacing: 11) {
            Image(systemName: "diamond.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(nsColor: .systemPurple))
                .padding(.top, 2)

            VStack(alignment: .leading, spacing: 7) {
                Text("Maintainer Decision Needed")
                    .font(.system(size: 12.5, weight: .bold))
                Text("Approve to create an isolated worktree, lease an available simulator, and run \(engineLabel) in Rex, or skip to archive from active triage.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Button {
                        Task { await store.approveAndRunTask(task.id) }
                    } label: {
                        Label("Approve & Run in Rex", systemImage: "play.fill")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(nsColor: .systemPurple))
                    .controlSize(.small)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                    Button {
                        Task { await store.skipTask(task.id) }
                    } label: {
                        Text("Skip")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                }
                .padding(.top, 1)
            }
            Spacer(minLength: 4)
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemPurple).opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemPurple).opacity(0.32), lineWidth: 0.75)
        )
    }

    private func physicalDeviceBanner(task: TaskRecord) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(nsColor: .systemOrange))
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                Text("Physical Device Verification Recommended")
                    .font(.system(size: 12.5, weight: .bold))
                Text("Simulator verification completed, but hardware-dependent behavior should be verified on a real iPhone via `make install` from the task worktree.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .systemOrange).opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color(nsColor: .systemOrange).opacity(0.3), lineWidth: 0.6)
        )
    }

    private func draftCard(draft: DraftRecord, task: TaskRecord?, highlighted: Bool) -> some View {
        let tone: K9StatusTone = {
            switch draft.status {
            case .pending: return .amber
            case .approved: return .green
            case .dismissed: return .gray
            }
        }()
        let statusText: String = {
            switch draft.status {
            case .pending: return "Pending Approval"
            case .approved: return "Published"
            case .dismissed: return "Dismissed"
            }
        }()

        return K9SectionCard(
            title: "GitHub \(draft.kind.rawValue.capitalized) Draft #\(String(draft.id)) · \(draft.targetLabel)",
            symbolName: "doc.text.fill"
        ) {
            K9StatusBadge(text: statusText, tone: tone)
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                Text(draft.body)
                    .font(.system(size: 12))
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .windowBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                highlighted ? Color.accentColor.opacity(0.45) : Color(nsColor: .separatorColor).opacity(0.6),
                                lineWidth: highlighted ? 1 : 0.5
                            )
                    )

                if draft.status == .pending {
                    HStack {
                        Text("Created \(draft.relativeCreatedAge)")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                        Spacer()
                        Button("Dismiss Draft") {
                            Task { await store.dismissDraft(draft.id) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                        Button {
                            onRequestPublishDraft(draft)
                        } label: {
                            Label("Approve & Publish...", systemImage: "paperplane.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(store.isPerformingAction || !store.connectionState.isConnected)
                    }
                }
            }
            .padding(12)
        }
    }

    private func liveRexConsoleCard(task: TaskRecord) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label("Live Rex Output", systemImage: "terminal.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                if let label = nonEmpty(task.rexSessionLabel) {
                    Text(label)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                }
                Spacer()
                if store.liveRexLoading {
                    ProgressView()
                        .controlSize(.small)
                        .colorScheme(.dark)
                }
                Button {
                    Task { await store.fetchLiveRexCapture(for: task.id) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.85))
                }
                .buttonStyle(K9PressableStyle())
                .help("Refresh Rex capture now")

                Button {
                    withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                        store.setLiveRexMode(false)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.7))
                }
                .buttonStyle(K9PressableStyle())
                .help("Hide Live Rex Output")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(red: 0.145, green: 0.155, blue: 0.18))

            Divider()
                .overlay(Color.white.opacity(0.1))

            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(
                            store.liveRexOutput.isEmpty
                                ? (task.rexSessionId == nil
                                    ? "No active Rex session attached to this task."
                                    : "Waiting for Rex pane output...")
                                : store.liveRexOutput
                        )
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Color(red: 0.85, green: 0.87, blue: 0.91))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)

                        Color.clear
                            .frame(height: 1)
                            .id("rex-output-bottom")
                    }
                }
                .onAppear {
                    proxy.scrollTo("rex-output-bottom", anchor: .bottom)
                }
                .onChange(of: store.liveRexOutput) {
                    proxy.scrollTo("rex-output-bottom", anchor: .bottom)
                }
            }
            .frame(minHeight: 160, maxHeight: 280)
            .background(Color(red: 0.095, green: 0.105, blue: 0.125))
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
        )
    }

    private func screenshotGalleryCard(
        task: TaskRecord,
        screenshots: [TaskScreenshot],
        checks: [RunCheckItem],
        simulatorName: String?
    ) -> some View {
        K9SectionCard(title: "Simulator Screenshot Gallery", symbolName: "iphone") {
            Text("\(screenshots.count) \(screenshots.count == 1 ? "capture" : "captures") · Click to inspect")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        } content: {
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(screenshots.enumerated()), id: \.element.id) { index, shot in
                        ScreenshotThumbnailCard(
                            index: index,
                            shot: shot,
                            reduceMotion: reduceMotion
                        ) {
                            onOpenLightbox(
                                ScreenshotLightboxContext(
                                    task: task,
                                    screenshots: screenshots,
                                    checks: checks,
                                    simulatorName: simulatorName,
                                    initialIndex: index
                                )
                            )
                        }
                    }
                }
                .padding(13)
            }
        }
    }

    private func fixesAppliedCard(fixes: [String]) -> some View {
        K9SectionCard(title: "Agent Fixes Applied", symbolName: "wrench.and.screwdriver.fill") {
            Text("\(fixes.count) \(fixes.count == 1 ? "fix" : "fixes")")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        } content: {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(Array(fixes.enumerated()), id: \.offset) { idx, fix in
                    HStack(alignment: .top, spacing: 9) {
                        Text("\(idx + 1)")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Color(nsColor: .systemPurple))
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(Color(nsColor: .systemPurple).opacity(0.15)))
                        Text(fix)
                            .font(.system(size: 12))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(13)
        }
    }

    private func checksChecklistCard(
        task: TaskRecord,
        checks: [RunCheckItem],
        screenshots: [TaskScreenshot],
        simulatorName: String?
    ) -> some View {
        let passedCount = checks.filter(\.passed).count

        return K9SectionCard(title: "Verification Checks", symbolName: "checkmark.seal.fill") {
            Text("\(passedCount) / \(checks.count) passed")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(passedCount == checks.count ? Color(nsColor: .systemGreen) : Color(nsColor: .systemOrange))
        } content: {
            VStack(spacing: 0) {
                ForEach(Array(checks.enumerated()), id: \.element.id) { idx, check in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(check.passed ? Color(nsColor: .systemGreen) : Color(nsColor: .systemRed))
                            .padding(.top, 1)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(check.name)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.primary)
                            if let notes = nonEmpty(check.notes) {
                                Text(notes)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        Spacer(minLength: 8)

                        if let shotName = check.screenshot,
                           let shotIndex = screenshots.firstIndex(where: { $0.filename == shotName }) {
                            Button {
                                onOpenLightbox(
                                    ScreenshotLightboxContext(
                                        task: task,
                                        screenshots: screenshots,
                                        checks: checks,
                                        simulatorName: simulatorName,
                                        initialIndex: shotIndex
                                    )
                                )
                            } label: {
                                Label("Shot", systemImage: "photo")
                                    .font(.system(size: 11, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 9)

                    if idx < checks.count - 1 {
                        Divider()
                            .padding(.leading, 37)
                    }
                }
            }
        }
    }

    private func detailsMarkdownCard(markdown: String) -> some View {
        K9SectionCard(title: "Detailed Verification Notes", symbolName: "doc.plaintext") {
            Button(showDetailsMarkdown ? "Collapse" : "Expand") {
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    showDetailsMarkdown.toggle()
                }
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11, weight: .semibold))
        } content: {
            Text(markdown)
                .font(.system(size: 12))
                .foregroundStyle(showDetailsMarkdown ? .primary : .secondary)
                .lineSpacing(3)
                .lineLimit(showDetailsMarkdown ? nil : 3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(13)
                .clipped()
                .animation(K9Motion.revealSpring(reduceMotion: reduceMotion), value: showDetailsMarkdown)
        }
    }

    private func bottomActionBar(task: TaskRecord, artifacts: TaskArtifacts) -> some View {
        let hasReport: Bool = {
            if artifacts.hasReport {
                return true
            }
            if let path = nonEmpty(task.reportPath) {
                return FileManager.default.fileExists(atPath: path)
            }
            return false
        }()
        let hasWorktree: Bool = {
            if let path = nonEmpty(task.worktreePath) {
                return FileManager.default.fileExists(atPath: path)
            }
            return false
        }()

        return HStack(spacing: 8) {
            Button {
                store.openHTMLReport(for: task)
            } label: {
                Label("Open Report", systemImage: "doc.text.magnifyingglass")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(!hasReport)

            Button {
                store.openGitHubURL(for: task)
            } label: {
                Label("Open GitHub", systemImage: "safari")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)

            Button {
                store.revealWorktreeInFinder(for: task)
            } label: {
                Label("Reveal Worktree", systemImage: "folder")
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            .disabled(!hasWorktree)

            Spacer(minLength: 8)

            if task.isRunningInRex {
                Button(role: .destructive) {
                    Task { await store.killTask(task.id) }
                } label: {
                    Label("Stop Rex", systemImage: "stop.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(nsColor: .systemRed))
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            } else if task.canApproveToRex {
                Button("Skip") {
                    Task { await store.skipTask(task.id) }
                }
                .buttonStyle(.bordered)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)

                Button {
                    Task { await store.approveAndRunTask(task.id) }
                } label: {
                    Label("Approve & Run in Rex", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            } else {
                Button {
                    Task { await store.rerunTask(task.id) }
                } label: {
                    Label("Rerun", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isPerformingAction || !store.connectionState.isConnected)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
    }

    private var emptyInspector: some View {
        VStack(spacing: 10) {
            Image(systemName: "sidebar.right")
                .font(.system(size: 32, weight: .ultraLight))
                .foregroundStyle(.tertiary)
            Text("Select a Task or Draft")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("Choose an item from the list to inspect verification checks, simulator screenshots, and live Rex activity.")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var shortRepoName: String {
        guard let repo = store.snapshot?.repo, !repo.isEmpty else { return "K9" }
        return repo.split(separator: "/").last.map(String.init) ?? repo
    }

    private func mergedFixes(task: TaskRecord, runResult: RunResult?) -> [String] {
        if let resultFixes = runResult?.fixesAppliedByAgent, !resultFixes.isEmpty {
            return resultFixes
        }
        return task.fixes
    }

    private func mergedDrafts(taskId: String, focusedDraft: DraftRecord?) -> [DraftRecord] {
        var list = store.drafts(for: taskId)
        if let focusedDraft, !list.contains(where: { $0.id == focusedDraft.id }) {
            list.insert(focusedDraft, at: 0)
        }
        return list
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

private struct ScreenshotThumbnailCard: View {
    let index: Int
    let shot: TaskScreenshot
    let reduceMotion: Bool
    let onTap: () -> Void

    @State private var isHovered: Bool = false

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 6) {
                K9AsyncThumbnailImage(url: shot.url)
                    .frame(width: 122, height: 264)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .padding(4)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color(red: 0.09, green: 0.095, blue: 0.11))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                    )

                Text("\(index + 1). \(shot.caption ?? shot.filename)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text(shot.filename)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(width: 130, alignment: .leading)
            .padding(7)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.48) : Color(nsColor: .separatorColor).opacity(0.65),
                        lineWidth: isHovered ? 1 : 0.5
                    )
            )
            .shadow(color: Color.black.opacity(isHovered ? 0.12 : 0.03), radius: isHovered ? 8 : 2, y: isHovered ? 4 : 1)
            .offset(y: (!reduceMotion && isHovered) ? -2 : 0)
        }
        .buttonStyle(K9PressableStyle(pressedScale: 0.98))
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
    }
}
