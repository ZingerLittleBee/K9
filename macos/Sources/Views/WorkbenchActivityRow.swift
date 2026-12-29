import SwiftUI

struct WorkbenchActivityRow: View {
    let activity: WorkbenchActivity?
    var isStreamingResponse: Bool = false

    private var isWriting: Bool {
        activity?.phase == "writing"
    }

    private var isCompacting: Bool {
        activity?.phase == "compacting"
    }

    private var isTool: Bool {
        activity?.phase == "tool" && activity?.toolName != nil
    }

    private var label: String {
        if isTool {
            return WorkbenchFormat.activityLabel(activity)
        }
        if isCompacting {
            return String(localized: "Summarizing earlier messages…")
        }
        if isWriting {
            return String(localized: "Writing the document…")
        }
        if isStreamingResponse {
            return String(localized: "Responding…")
        }
        return WorkbenchFormat.activityLabel(activity)
    }

    private var detailText: String? {
        guard let detail = activity?.detail else { return nil }
        if isWriting, let count = Int(detail) {
            return String(localized: "\(count.formatted()) characters")
        }
        return detail
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Group {
                if let detail = detailText {
                    ViewThatFits(in: .horizontal) {
                        row(detail: detail, now: context.date)
                        row(detail: nil, now: context.date)
                    }
                } else {
                    row(detail: nil, now: context.date)
                }
            }
        }
    }

    private func row(detail: String?, now: Date) -> some View {
        let detailWidth = K9TextScale.shared.scaled(72)
        return HStack(alignment: .center, spacing: 8) {
            K9Spinner()
            if let activity, activity.phase == "tool", let name = activity.toolName {
                Image(systemName: WorkbenchFormat.toolSymbol(name))
                    .font(.k9Icon(K9IconSize.compact, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
            } else if isWriting {
                Image(systemName: "pencil")
                    .font(.k9Icon(K9IconSize.compact, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
            } else if isStreamingResponse {
                Image(systemName: "text.bubble")
                    .font(.k9Icon(K9IconSize.compact, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
            }
            Text(label)
                .font(.k9(.caption, weight: .medium))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(1)
                .layoutPriority(1)
            if let detail {
                Text(verbatim: detail)
                    .font(.k9(.meta, design: isTool ? .monospaced : .default))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(minWidth: detailWidth, idealWidth: detailWidth, maxWidth: .infinity, alignment: .leading)
            } else {
                Spacer(minLength: 6)
            }
            if let activity {
                if activity.step > 0 {
                    Text(String(localized: "Step \(activity.step)"))
                        .font(.k9(.meta))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                        .fixedSize()
                }
                let elapsed = WorkbenchFormat.elapsed(since: activity.turnStartedAt, now: now)
                if !elapsed.isEmpty {
                    Text(elapsed)
                        .font(.k9(.meta))
                        .monospacedDigit()
                        .foregroundStyle(K9TextColor.tertiary)
                        .fixedSize()
                }
            }
        }
    }
}
