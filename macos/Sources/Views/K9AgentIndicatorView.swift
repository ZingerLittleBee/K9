import SwiftUI

struct K9AgentIndicatorView: View {
    enum Mark: Equatable {
        case working
        case blocked
        case replied
        case progress(Int)
        case finished
        case failed
    }

    let mark: Mark
    let label: String
    let tooltip: String
    let inverted: Bool

    @Environment(\.colorScheme) private var colorScheme

    init(mark: Mark, label: String, message: String? = nil, inverted: Bool = false) {
        self.mark = mark
        self.label = label
        self.inverted = inverted
        if let message, !message.isEmpty {
            tooltip = "\(label)\n\(message)"
        } else {
            tooltip = label
        }
    }

    init(indicator: K9AgentIndicator, inverted: Bool) {
        let label = Self.label(indicator)
        switch indicator {
        case .working(let status):
            self.init(mark: .working, label: label, message: status.message, inverted: inverted)
        case .blocked(let status):
            self.init(mark: .blocked, label: label, message: status.message, inverted: inverted)
        case .replied(let status):
            self.init(
                mark: status?.state == .error ? .failed : .replied,
                label: label,
                message: status?.message,
                inverted: inverted
            )
        }
    }

    var body: some View {
        let side = K9TextScale.shared.scaled(12)
        markView
            .frame(width: side, height: side)
            .contentShape(Rectangle())
            .help(tooltip)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
    }

    @ViewBuilder
    private var markView: some View {
        switch mark {
        case .working, .progress:
            K9Spinner()
                .tint(inverted ? Color.white : nil)
                .environment(\.colorScheme, inverted ? .dark : colorScheme)
        case .blocked:
            dot(K9Hue.amber.symbolColor, isRinged: inverted)
        case .replied:
            dot(inverted ? Color.white : K9Hue.blue.symbolColor)
        case .finished:
            dot(inverted ? Color.white : K9Hue.green.symbolColor)
        case .failed:
            dot(K9Hue.red.symbolColor, isRinged: inverted)
        }
    }

    private func dot(_ color: Color, isRinged: Bool = false) -> some View {
        let side = K9TextScale.shared.scaled(7)
        return Circle()
            .fill(color)
            .frame(width: side, height: side)
            .overlay(
                Circle()
                    .strokeBorder(isRinged ? Color.white : Color.clear, lineWidth: 1.5)
                    .frame(width: side + 2, height: side + 2)
            )
    }

    static func label(_ indicator: K9AgentIndicator) -> String {
        switch indicator {
        case .working(let status):
            let name = agentName(status.app)
            return String(localized: "\(name) is working")
        case .blocked(let status):
            let name = agentName(status.app)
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
            let name = agentName(status?.app)
            if status?.state == .error {
                return String(localized: "\(name) stopped with an error")
            }
            return String(localized: "New reply from \(name)")
        }
    }

    static func agentName(_ rawApp: String?) -> String {
        guard let app = rawApp?.trimmingCharacters(in: .whitespacesAndNewlines), !app.isEmpty else {
            return String(localized: "Agent")
        }
        if let artwork = K9HarnessMark.artwork(for: app) {
            return artwork.displayName
        }
        return app
            .split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == " " })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }
}
