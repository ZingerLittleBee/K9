import SwiftUI

extension TaskCommentEntry {
    var kindText: Text {
        switch kind {
        case .comment:
            return Text(String(localized: "Commented"))
        case .review:
            switch (state ?? "").uppercased() {
            case "APPROVED":
                return Text(String(localized: "Approved"))
            case "CHANGES_REQUESTED":
                return Text(String(localized: "Requested Changes"))
            default:
                return Text(String(localized: "Reviewed"))
            }
        case .reviewComment:
            guard let path, !path.isEmpty else {
                return Text(String(localized: "Commented"))
            }
            return Text("Commented on \(Text(verbatim: path).font(.k9(.meta, weight: .medium, design: .monospaced)))")
        }
    }

    var kindColor: Color {
        guard kind == .review else { return K9TextColor.secondary }
        switch (state ?? "").uppercased() {
        case "APPROVED":
            return K9Hue.green.textColor
        case "CHANGES_REQUESTED":
            return K9Hue.red.textColor
        default:
            return K9TextColor.secondary
        }
    }

    var sourceLabel: String? {
        guard let source = source?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty else {
            return nil
        }
        if let hashIndex = source.lastIndex(of: "#") {
            let digits = source[source.index(after: hashIndex)...].prefix(while: \.isNumber)
            if !digits.isEmpty {
                return String(localized: "on issue #\(String(digits))")
            }
        }
        return source
    }

    var plainPreview: String {
        Self.plainPreview(body)
    }

    static func plainPreview(_ markdown: String) -> String {
        var text = markdown
        let rules: [(String, String)] = [
            ("(?s)<!--.*?-->", " "),
            ("(?s)```.*?```", " "),
            ("!\\[[^\\]]*\\]\\([^)]*\\)", " "),
            ("\\[([^\\]]*)\\]\\([^)]*\\)", "$1"),
            ("<[^>]+>", " "),
            ("(?m)^\\s{0,3}(#{1,6}|>|[-*+]|\\d+\\.)\\s+", ""),
            ("\\*\\*|__|~~|`", ""),
            ("\\s+", " ")
        ]
        for (pattern, template) in rules {
            text = text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension TaskCommentK9State {
    var label: String {
        switch self {
        case .read:
            return String(localized: "K9 Read")
        case .reading:
            return String(localized: "K9 Reading")
        case .queued:
            return String(localized: "Waiting for K9")
        case .skipped:
            return String(localized: "Not Read by K9")
        }
    }

    var symbolName: String {
        switch self {
        case .read:
            return "checkmark"
        case .reading:
            return "ellipsis"
        case .queued:
            return "clock"
        case .skipped:
            return "minus.circle"
        }
    }

    var hue: K9Hue? {
        switch self {
        case .read, .skipped:
            return nil
        case .reading:
            return .indigo
        case .queued:
            return .amber
        }
    }

    func help(reason: String?) -> String {
        switch self {
        case .read:
            return String(localized: "A K9 run has read this comment")
        case .reading:
            return String(localized: "The current K9 run is reading this comment")
        case .queued, .skipped:
            switch reason {
            case "after_run":
                return String(localized: "K9 reads it after the current run")
            case "next_sync":
                return String(localized: "K9 starts a re-check at the next GitHub sync")
            case "needs_decision":
                return String(localized: "The task waits for your decision, so K9 doesn't follow up on comments")
            case "on_hold":
                return String(localized: "The task is on hold, so K9 doesn't follow up on comments")
            case "failed":
                return String(localized: "The last run failed, so K9 doesn't follow up on comments")
            case "manual_autonomy":
                return String(localized: "Autonomy is manual for this task, so K9 only notifies you")
            default:
                return String(localized: "K9 doesn't follow up on comments in the task's current state")
            }
        }
    }
}
