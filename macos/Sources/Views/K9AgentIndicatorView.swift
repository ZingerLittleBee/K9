import SwiftUI

struct K9AgentIndicatorView: View {
    let indicator: K9AgentIndicator
    let inverted: Bool

    var body: some View {
        let label = Self.label(indicator)
        let side = K9TextScale.shared.scaled(12)
        mark(side: side)
            .frame(width: side, height: side)
            .contentShape(Rectangle())
            .help(Self.help(indicator, label: label))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
    }

    @ViewBuilder
    private func mark(side: CGFloat) -> some View {
        let dot = side * 0.68
        switch indicator {
        case .working:
            ProgressView()
                .controlSize(.small)
                .scaleEffect(side / 16)
                .tint(inverted ? Color.white : nil)
        case .blocked:
            Circle()
                .fill(K9Hue.amber.symbolColor)
                .frame(width: dot, height: dot)
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(inverted ? 1 : 0), lineWidth: 1.5)
                        .frame(width: dot + 2, height: dot + 2)
                )
        case .replied:
            Circle()
                .fill(inverted ? Color.white : K9Hue.blue.symbolColor)
                .frame(width: dot, height: dot)
        }
    }

    static func label(_ indicator: K9AgentIndicator) -> String {
        switch indicator {
        case .working(let status):
            let name = agentName(status)
            return String(localized: "\(name) is working")
        case .blocked(let status):
            let name = agentName(status)
            switch status.kind {
            case "permission":
                return String(localized: "\(name) needs your permission")
            case "question":
                return String(localized: "\(name) has a question for you")
            case "auth":
                return String(localized: "\(name) needs you to sign in")
            default:
                return String(localized: "\(name) is waiting for you")
            }
        case .replied(let status):
            let name = agentName(status)
            if status?.state == .error {
                return String(localized: "\(name) stopped with an error")
            }
            return String(localized: "New reply from \(name)")
        }
    }

    private static func help(_ indicator: K9AgentIndicator, label: String) -> String {
        let status: K9AgentStatus? = {
            switch indicator {
            case .working(let status), .blocked(let status):
                return status
            case .replied(let status):
                return status
            }
        }()
        guard let message = status?.message, !message.isEmpty else { return label }
        return "\(label)\n\(message)"
    }

    private static func agentName(_ status: K9AgentStatus?) -> String {
        guard let app = status?.app?.trimmingCharacters(in: .whitespacesAndNewlines), !app.isEmpty else {
            return String(localized: "Agent")
        }
        return app
            .split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == " " })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }
}
