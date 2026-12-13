import Charts
import SwiftUI

enum ApiUsagePalette {
    private static let hues: [K9Hue] = [.blue, .purple, .green, .amber, .cyan, .indigo, .red, .yellow]

    static func providers(in report: ApiUsageReport) -> [String] {
        var names = report.channels.map(\.provider)
        names.append(contentsOf: Set(report.days.map(\.provider)).subtracting(names).sorted())
        return names
    }

    static func color(for provider: String, in report: ApiUsageReport) -> Color {
        let index = providers(in: report).firstIndex(of: provider) ?? 0
        return hues[index % hues.count].baseColor
    }
}

struct ApiUsageSummaryTiles: View {
    let report: ApiUsageReport
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 8) {
            tile(String(localized: "Today"), report.today)
            tile(String(localized: "This Month"), report.month)
            tile(String(localized: "All Time"), report.total)
        }
        .padding(14)
    }

    private func tile(_ title: String, _ totals: ApiUsageTotals) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
            Text(verbatim: K9Formatter.usd(totals.costUsd))
                .font(.system(size: 18, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(totals.calls > 0 ? Color.primary : K9TextColor.tertiary)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(String(localized: "\(totals.calls) calls"))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(K9TextColor.tertiary)
                .lineLimit(1)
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
        .help(totals.breakdownText)
    }
}

struct ApiUsageDailyChart: View {
    let report: ApiUsageReport
    @State private var selectedDate: Date?

    private static let dayCount = 30

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private struct Point: Identifiable {
        let id: String
        let day: Date
        let provider: String
        let cost: Double
    }

    private var calendar: Calendar {
        Calendar.current
    }

    private var lastDay: Date {
        calendar.startOfDay(for: K9Formatter.parseISO(report.generatedAt) ?? Date())
    }

    private var days: [Date] {
        (0..<Self.dayCount).compactMap { offset in
            calendar.date(byAdding: .day, value: offset - (Self.dayCount - 1), to: lastDay)
        }
    }

    private var providers: [String] {
        let used = Set(report.days.map(\.provider))
        return ApiUsagePalette.providers(in: report).filter { used.contains($0) }
    }

    private func dayStart(of row: ApiUsageDay) -> Date? {
        Self.dayFormatter.date(from: row.date).map { calendar.startOfDay(for: $0) }
    }

    private func chartPoints(days: [Date], providers: [String]) -> [Point] {
        let window = Set(days)
        var covered = Set<Date>()
        var result: [Point] = []
        for row in report.days {
            guard let day = dayStart(of: row), window.contains(day) else { continue }
            covered.insert(day)
            result.append(Point(id: "\(row.date)|\(row.provider)", day: day, provider: row.provider, cost: row.costUsd))
        }
        if let filler = providers.first {
            for day in days where !covered.contains(day) {
                result.append(Point(id: "\(Self.dayFormatter.string(from: day))|", day: day, provider: filler, cost: 0))
            }
        }
        return result
    }

    private var selectedDay: Date? {
        guard let selectedDate else { return nil }
        let day = calendar.startOfDay(for: selectedDate)
        return days.contains(day) ? day : nil
    }

    private func usageRows(on day: Date) -> [ApiUsageDay] {
        let key = Self.dayFormatter.string(from: day)
        return report.days.filter { $0.date == key }
    }

    var body: some View {
        let days = self.days
        let providers = self.providers
        let points = chartPoints(days: days, providers: providers)
        let start = days.first ?? lastDay
        let end = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Last 30 Days")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                Spacer(minLength: 8)
                if let selected = selectedDay {
                    selectionSummary(day: selected)
                }
            }
            Chart {
                ForEach(points) { point in
                    BarMark(
                        x: .value("Date", point.day, unit: .day),
                        y: .value("Cost", point.cost)
                    )
                    .foregroundStyle(by: .value("Provider", point.provider))
                }
                if let selected = selectedDay {
                    RuleMark(x: .value("Date", selected, unit: .day))
                        .foregroundStyle(Color.primary.opacity(0.16))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }
            }
            .chartForegroundStyleScale(
                domain: providers,
                range: providers.map { ApiUsagePalette.color(for: $0, in: report) }
            )
            .chartXScale(domain: start...end)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(verbatim: K9Formatter.usd(amount))
                        }
                    }
                }
            }
            .chartLegend(position: .bottom, alignment: .leading, spacing: 10)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle()
                        .fill(Color.clear)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                guard let plotFrame = proxy.plotFrame else {
                                    selectedDate = nil
                                    return
                                }
                                let origin = geometry[plotFrame].origin
                                selectedDate = proxy.value(atX: location.x - origin.x, as: Date.self)
                            case .ended:
                                selectedDate = nil
                            }
                        }
                }
            }
            .frame(height: 170)
        }
        .padding(14)
    }

    private func selectionSummary(day: Date) -> some View {
        let rows = usageRows(on: day)
        let cost = rows.reduce(0.0) { $0 + $1.costUsd }
        let calls = rows.reduce(0) { $0 + $1.calls }
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(day, format: .dateTime.month(.abbreviated).day())
                .font(.system(size: 11, weight: .semibold))
            Text(verbatim: K9Formatter.usd(cost))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
            Text(String(localized: "\(calls) calls"))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(K9TextColor.tertiary)
        }
        .lineLimit(1)
    }
}

struct ApiUsagePurposeList: View {
    let purposes: [ApiUsagePurposeTotal]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("This Month by Purpose")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(purposes) { item in
                    GridRow {
                        Text(ApiUsagePurpose.label(for: item.purpose))
                            .font(.system(size: 12))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(String(localized: "\(item.calls) calls"))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(K9TextColor.tertiary)
                            .gridColumnAlignment(.trailing)
                        Text(verbatim: K9Formatter.usd(item.costUsd))
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .gridColumnAlignment(.trailing)
                    }
                }
            }
        }
        .padding(14)
    }
}

struct TaskApiUsageCardView: View {
    let usage: TaskApiUsage
    let reduceMotion: Bool

    @Environment(\.colorScheme) private var colorScheme
    @State private var isExpanded = false

    var body: some View {
        K9CollapsibleSectionCard(
            title: String(localized: "API Usage"),
            symbolName: "chart.bar",
            isExpanded: isExpanded,
            reduceMotion: reduceMotion,
            onToggle: { isExpanded.toggle() }
        ) {
            HStack(alignment: .center, spacing: 6) {
                Text(verbatim: usage.totals.isFullyUnpriced ? String(localized: "No Price") : K9Formatter.usd(usage.totals.costUsd))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(usage.totals.isFullyUnpriced ? K9Hue.amber.textColor : Color.primary)
                Text(verbatim: "·")
                    .foregroundStyle(K9TextColor.tertiary)
                Text(String(localized: "\(usage.totals.calls) calls"))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
            }
            .help(usage.totals.breakdownText)
        } content: {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(usage.entries.reversed()) { entry in
                    entryRow(entry)
                }
            }
            .padding(12)
        }
    }

    private func entryRow(_ entry: ApiUsageEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 6) {
                Text(verbatim: stamp(entry.createdAt))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
                Text(ApiUsagePurpose.label(for: entry.purpose))
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                if !entry.ok {
                    K9MetaTag(text: String(localized: "Call Failed"), symbolName: "exclamationmark.triangle", hue: .red)
                        .help(String(localized: "The response was billed, but K9 couldn't use it."))
                }
                Spacer(minLength: 4)
                if let cost = entry.costUsd {
                    Text(verbatim: K9Formatter.usd(cost))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                } else {
                    K9MetaTag(text: String(localized: "No Price"), hue: .amber)
                }
            }
            HStack(alignment: .center, spacing: 6) {
                Text(verbatim: "\(entry.provider) · \(entry.model)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Text(String(localized: "In \(K9Formatter.compactCount(entry.inputTokens)) · Out \(K9Formatter.compactCount(entry.outputTokens)) · Cache \(K9Formatter.compactCount(entry.cacheReadTokens + entry.cacheWriteTokens))"))
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .padding(9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(K9Surface.subtleFill(colorScheme))
        )
        .help(entry.totals.breakdownText)
    }

    private func stamp(_ iso: String) -> String {
        guard let date = K9Formatter.parseISO(iso) else { return "-" }
        if Calendar.current.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}
