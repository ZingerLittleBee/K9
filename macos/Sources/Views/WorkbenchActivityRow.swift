import SwiftUI

struct WorkbenchActivityRow: View {
    let activity: WorkbenchActivity?
    var isStreamingResponse: Bool = false

    private var isWriting: Bool {
        activity?.phase == "writing"
    }

    private var isTool: Bool {
        activity?.phase == "tool" && activity?.toolName != nil
    }

    private var label: String {
        if isTool {
            return WorkbenchFormat.activityLabel(activity)
        }
        if isWriting {
            return String(localized: "Writing the document")
        }
        if isStreamingResponse {
            return String(localized: "Responding")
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
            HStack(alignment: .center, spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.8)
                    .frame(width: 16, height: 16)
                if let activity, activity.phase == "tool", let name = activity.toolName {
                    Image(systemName: WorkbenchFormat.toolSymbol(name))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(K9Hue.purple.symbolColor)
                } else if isWriting {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(K9Hue.purple.symbolColor)
                } else if isStreamingResponse {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(K9Hue.purple.symbolColor)
                }
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(K9Hue.purple.textColor)
                if let detail = detailText {
                    Text(verbatim: detail)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(K9TextColor.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 6)
                if let activity {
                    Text(String(localized: "Step \(activity.step)"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(K9TextColor.tertiary)
                    Text(WorkbenchFormat.elapsed(since: activity.turnStartedAt, now: context.date))
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(K9TextColor.tertiary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                    .fill(K9Hue.purple.softFillColor.opacity(0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: K9Radius.card, style: .continuous)
                    .strokeBorder(K9Hue.purple.borderColor.opacity(0.6), lineWidth: 0.5)
            )
        }
    }
}
