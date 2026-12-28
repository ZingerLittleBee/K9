import AppKit
import Charts
import SwiftUI

enum ApiUsagePalette {
    private static let hues: [K9Hue] = [.blue, .green, .indigo, .amber, .cyan, .yellow, .purple, .red]

    static func providers(in report: ApiUsageReport) -> [String] {
        var names = report.channels.map(\.provider)
        names.append(contentsOf: Set(report.days.map(\.provider)).subtracting(names).sorted())
        return names
    }

    static func colorMap(for providers: [String]) -> [String: Color] {
        var map: [String: Color] = [:]
        map.reserveCapacity(providers.count)
        for (index, provider) in providers.enumerated() {
            map[provider] = hues[index % hues.count].baseColor
        }
        return map
    }

    static func legendTitles(for providers: [String]) -> [String] {
        let titles = providers.map { K9HarnessMark.displayTitle(for: $0) }
        return zip(providers, titles).map { provider, title in
            titles.filter { $0 == title }.count > 1 ? provider : title
        }
    }
}

struct ApiUsageSummaryTiles: View {
    let report: ApiUsageReport

    var body: some View {
        HStack(spacing: 20) {
            tile(String(localized: "Today"), report.today)
            tile(String(localized: "This Month"), report.month)
            tile(String(localized: "All Time"), report.total)
        }
        .padding(K9Layout.cardInset)
    }

    private func tile(_ title: String, _ totals: ApiUsageTotals) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
            Text(verbatim: totals.isFullySubscription ? String(localized: "Subscription") : K9Formatter.usd(totals.costUsd))
                .font(.k9(.title, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(totals.calls > 0 ? K9TextColor.primary : K9TextColor.tertiary)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(String(localized: "\(totals.calls) calls"))
                .font(.k9(.meta))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(totals.breakdownText)
    }
}

struct ApiUsageDailyChart: View, Equatable {
    let report: ApiUsageReport
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedDate: Date?

    private static let dayCount = 30
    private static let minLabelRoom: TimeInterval = 5 * 86_400

    @MainActor
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    @MainActor
    private static var cachedReport: ApiUsageReport?
    @MainActor
    private static var cachedData: PreparedData?

    private struct Point: Identifiable {
        let id: String
        let day: Date
        let provider: String
        let cost: Double
    }

    private struct DaySummary {
        let cost: Double
        let calls: Int
    }

    private struct PreparedData {
        let daySet: Set<Date>
        let start: Date
        let end: Date
        let providers: [String]
        let providerColors: [Color]
        let legendTitles: [String]
        let points: [Point]
        let summaries: [Date: DaySummary]
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.report == rhs.report
    }

    @MainActor
    private static func preparedData(for report: ApiUsageReport) -> PreparedData {
        if cachedReport == report, let cachedData {
            return cachedData
        }
        let calendar = Calendar.current
        let lastDay = calendar.startOfDay(for: K9Formatter.parseISO(report.generatedAt) ?? Date())
        let days: [Date] = (0..<dayCount).compactMap { offset in
            calendar.date(byAdding: .day, value: offset - (dayCount - 1), to: lastDay)
        }
        let daySet = Set(days)
        let start = days.first ?? lastDay
        let end = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay

        let allProviders = ApiUsagePalette.providers(in: report)
        let used = Set(report.days.map(\.provider))
        let providers = allProviders.filter { used.contains($0) }
        let colorMap = ApiUsagePalette.colorMap(for: allProviders)
        let providerColors = providers.map { colorMap[$0] ?? K9Hue.blue.baseColor }

        var covered = Set<Date>()
        var points: [Point] = []
        var summaries: [Date: DaySummary] = [:]
        points.reserveCapacity(max(days.count, report.days.count))

        for row in report.days {
            guard let day = dayFormatter.date(from: row.date).map({ calendar.startOfDay(for: $0) }),
                  daySet.contains(day)
            else { continue }
            covered.insert(day)
            points.append(Point(id: "\(row.date)|\(row.provider)", day: day, provider: row.provider, cost: row.costUsd))
            let existing = summaries[day] ?? DaySummary(cost: 0, calls: 0)
            summaries[day] = DaySummary(cost: existing.cost + row.costUsd, calls: existing.calls + row.calls)
        }
        if let filler = providers.first {
            for day in days where !covered.contains(day) {
                points.append(Point(id: "\(dayFormatter.string(from: day))|", day: day, provider: filler, cost: 0))
            }
        }

        let data = PreparedData(
            daySet: daySet,
            start: start,
            end: end,
            providers: providers,
            providerColors: providerColors,
            legendTitles: ApiUsagePalette.legendTitles(for: providers),
            points: points,
            summaries: summaries
        )
        cachedReport = report
        cachedData = data
        return data
    }

    var body: some View {
        let data = Self.preparedData(for: report)
        let selected = selectedDate.flatMap { data.daySet.contains($0) ? $0 : nil }
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Last 30 Days")
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                Spacer(minLength: 8)
                if let selected {
                    selectionSummary(day: selected, summary: data.summaries[selected] ?? DaySummary(cost: 0, calls: 0))
                }
            }
            Chart {
                ForEach(data.points) { point in
                    BarMark(
                        x: .value("Date", point.day, unit: .day),
                        y: .value("Cost", point.cost)
                    )
                    .foregroundStyle(by: .value("Provider", point.provider))
                }
                if let selected {
                    RuleMark(x: .value("Date", selected, unit: .day))
                        .foregroundStyle(K9Surface.strongBorder(colorScheme))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }
            }
            .chartForegroundStyleScale(
                domain: data.providers,
                range: data.providerColors
            )
            .chartXScale(domain: data.start...data.end)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 7)) { value in
                    if let day = value.as(Date.self), data.end.timeIntervalSince(day) > Self.minLabelRoom {
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                            .font(.k9(.meta))
                            .foregroundStyle(K9TextColor.tertiary)
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(
                            value.index == 0
                                ? K9Surface.strongBorder(colorScheme)
                                : K9Surface.hairlineBorder(colorScheme)
                        )
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(verbatim: Self.axisLabel(amount))
                                .font(.k9(.meta))
                                .monospacedDigit()
                                .foregroundStyle(K9TextColor.tertiary)
                        }
                    }
                }
            }
            .chartLegend(.hidden)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let plotFrame = proxy.plotFrame {
                        let plotRect = geometry[plotFrame]
                        ChartPointerTrackingOverlay { location in
                            guard let location else {
                                if selectedDate != nil {
                                    selectedDate = nil
                                }
                                return
                            }
                            let snapped = proxy
                                .value(atX: location.x, as: Date.self)
                                .map { Calendar.current.startOfDay(for: $0) }
                            let nextDay = snapped.flatMap { data.daySet.contains($0) ? $0 : nil }
                            if selectedDate != nextDay {
                                selectedDate = nextDay
                            }
                        }
                        .frame(width: plotRect.width, height: plotRect.height)
                        .position(x: plotRect.midX, y: plotRect.midY)
                    }
                }
            }
            .frame(height: K9TextScale.shared.scaled(150))
            legend(data)
        }
        .padding(K9Layout.cardInset)
    }

    private static func axisLabel(_ amount: Double) -> String {
        amount == amount.rounded() ? "$\(Int(amount))" : K9Formatter.usd(amount)
    }

    private func legend(_ data: PreparedData) -> some View {
        K9FlowLayout(spacing: K9Layout.factGap, lineSpacing: 4) {
            ForEach(data.providers.indices, id: \.self) { index in
                HStack(alignment: .center, spacing: 4) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(data.providerColors[index])
                        .k9IconSlot(8, height: 8)
                        .accessibilityHidden(true)
                    Text(verbatim: data.legendTitles[index])
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private func selectionSummary(day: Date, summary: DaySummary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(day, format: .dateTime.month(.abbreviated).day())
                .font(.k9(.meta, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
            Text(verbatim: K9Formatter.usd(summary.cost))
                .font(.k9(.meta, weight: .medium))
                .foregroundStyle(K9TextColor.primary)
                .monospacedDigit()
            Text(String(localized: "\(summary.calls) calls"))
                .font(.k9(.meta))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.tertiary)
        }
        .lineLimit(1)
    }
}

private struct ChartPointerTrackingOverlay: NSViewRepresentable {
    let onLocationChange: (CGPoint?) -> Void

    func makeNSView(context: Context) -> TrackingView {
        let view = TrackingView()
        view.onLocationChange = onLocationChange
        return view
    }

    func updateNSView(_ nsView: TrackingView, context: Context) {
        nsView.onLocationChange = onLocationChange
    }

    final class TrackingView: NSView {
        var onLocationChange: ((CGPoint?) -> Void)?
        private var trackingArea: NSTrackingArea?
        private weak var observedScrollView: NSScrollView?
        private weak var observedClipView: NSClipView?
        private var isLiveScrolling = false
        private var suppressHoverUntil: TimeInterval = 0
        private var hasReportedHover = false

        override var isFlipped: Bool { true }
        override var isOpaque: Bool { false }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            attachScrollObservers()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                clearHoverIfNeeded()
                detachScrollObservers()
            } else {
                attachScrollObservers()
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let trackingArea {
                removeTrackingArea(trackingArea)
            }
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                owner: self
            )
            addTrackingArea(area)
            trackingArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            super.mouseEntered(with: event)
            handlePointer(with: event)
        }

        override func mouseMoved(with event: NSEvent) {
            super.mouseMoved(with: event)
            handlePointer(with: event)
        }

        override func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            clearHoverIfNeeded()
        }

        private func handlePointer(with event: NSEvent) {
            guard !isLiveScrolling, ProcessInfo.processInfo.systemUptime >= suppressHoverUntil else {
                clearHoverIfNeeded()
                return
            }
            let point = convert(event.locationInWindow, from: nil)
            if bounds.contains(point) {
                hasReportedHover = true
                onLocationChange?(point)
            } else {
                clearHoverIfNeeded()
            }
        }

        private func clearHoverIfNeeded() {
            guard hasReportedHover else { return }
            hasReportedHover = false
            onLocationChange?(nil)
        }

        private func attachScrollObservers() {
            guard window != nil else {
                detachScrollObservers()
                return
            }
            let scrollView = enclosingScrollView
            if observedScrollView === scrollView && observedClipView === scrollView?.contentView {
                return
            }
            detachScrollObservers()
            guard let scrollView else { return }
            observedScrollView = scrollView
            let clipView = scrollView.contentView
            observedClipView = clipView
            clipView.postsBoundsChangedNotifications = true
            let center = NotificationCenter.default
            center.addObserver(
                self,
                selector: #selector(liveScrollWillStart(_:)),
                name: NSScrollView.willStartLiveScrollNotification,
                object: scrollView
            )
            center.addObserver(
                self,
                selector: #selector(liveScrollDidEnd(_:)),
                name: NSScrollView.didEndLiveScrollNotification,
                object: scrollView
            )
            center.addObserver(
                self,
                selector: #selector(scrollBoundsDidChange(_:)),
                name: NSView.boundsDidChangeNotification,
                object: clipView
            )
        }

        private func detachScrollObservers() {
            let center = NotificationCenter.default
            if let scrollView = observedScrollView {
                center.removeObserver(self, name: NSScrollView.willStartLiveScrollNotification, object: scrollView)
                center.removeObserver(self, name: NSScrollView.didEndLiveScrollNotification, object: scrollView)
            }
            if let clipView = observedClipView {
                center.removeObserver(self, name: NSView.boundsDidChangeNotification, object: clipView)
            }
            observedScrollView = nil
            observedClipView = nil
            isLiveScrolling = false
        }

        @objc private func liveScrollWillStart(_ notification: Notification) {
            isLiveScrolling = true
            suppressHoverUntil = ProcessInfo.processInfo.systemUptime + 0.15
            clearHoverIfNeeded()
        }

        @objc private func liveScrollDidEnd(_ notification: Notification) {
            isLiveScrolling = false
            suppressHoverUntil = ProcessInfo.processInfo.systemUptime + 0.05
        }

        @objc private func scrollBoundsDidChange(_ notification: Notification) {
            suppressHoverUntil = ProcessInfo.processInfo.systemUptime + 0.15
            clearHoverIfNeeded()
        }
    }
}

struct ApiUsagePurposeList: View {
    let purposes: [ApiUsagePurposeTotal]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("This Month by Purpose")
                .font(.k9(.caption, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(purposes) { item in
                    GridRow {
                        Text(ApiUsagePurpose.label(for: item.purpose))
                            .font(.k9(.caption))
                            .foregroundStyle(K9TextColor.primary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(String(localized: "\(item.calls) calls"))
                            .font(.k9(.meta))
                            .monospacedDigit()
                            .foregroundStyle(K9TextColor.tertiary)
                            .gridColumnAlignment(.trailing)
                        Text(verbatim: item.isFullySubscription ? String(localized: "Subscription") : K9Formatter.usd(item.costUsd))
                            .font(.k9(.caption))
                            .foregroundStyle(K9TextColor.primary)
                            .monospacedDigit()
                            .gridColumnAlignment(.trailing)
                    }
                }
            }
        }
        .padding(K9Layout.cardInset)
    }
}

struct TaskApiUsageCardView: View {
    let usage: TaskApiUsage
    let reduceMotion: Bool

    @K9StoredExpansion("k9.inspector.apiUsageExpanded") private var isExpanded = false

    private var amount: String {
        if usage.totals.isFullySubscription {
            return String(localized: "Subscription")
        }
        return usage.totals.isFullyUnpriced ? String(localized: "No Price") : K9Formatter.usd(usage.totals.costUsd)
    }

    var body: some View {
        K9CollapsibleSection(
            title: String(localized: "API Usage"),
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: { isExpanded.toggle() }
        ) {
            Text(verbatim: "\(amount) · \(String(localized: "\(usage.totals.calls) calls"))")
                .font(.k9(.meta))
                .monospacedDigit()
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .help(usage.totals.breakdownText)
        } content: {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(usage.entries.reversed().enumerated()), id: \.element.id) { index, entry in
                    if index > 0 {
                        K9RowDivider()
                    }
                    entryRow(entry)
                }
            }
        }
    }

    private func entryRow(_ entry: ApiUsageEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 6) {
                Text(verbatim: K9Formatter.formatStamp(entry.createdAt))
                    .font(.k9(.meta))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                Text(ApiUsagePurpose.label(for: entry.purpose))
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                if !entry.ok {
                    K9StatusBadge(text: String(localized: "Call Failed"), tone: .red, symbolName: "xmark.circle.fill")
                        .help(String(localized: "The response was billed, but K9 couldn't use it."))
                }
                Spacer(minLength: 4)
                if entry.isSubscription {
                    K9MetaTag(text: String(localized: "Subscription"))
                } else if let cost = entry.costUsd {
                    Text(verbatim: K9Formatter.usd(cost))
                        .font(.k9(.meta, weight: .medium))
                        .foregroundStyle(K9TextColor.primary)
                        .monospacedDigit()
                } else {
                    K9MetaTag(text: String(localized: "No Price"))
                }
            }
            K9AdaptiveRow(alignment: .center, horizontalSpacing: 6, verticalSpacing: 2) {
                Text(verbatim: "\(K9HarnessMark.displayTitle(for: entry.provider)) · \(entry.model)")
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } trailing: {
                Text(String(localized: "In \(K9Formatter.compactCount(entry.inputTokens)) · Out \(K9Formatter.compactCount(entry.outputTokens)) · Cache \(K9Formatter.compactCount(entry.cacheReadTokens + entry.cacheWriteTokens))"))
                    .font(.k9(.meta))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, K9Layout.cardInset)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(entry.totals.breakdownText)
    }
}
