import SwiftUI

private enum LiveRexHostMetrics {
    static let horizontalPadding: CGFloat = 9
    static let iconSlot: CGFloat = 22
    static let spacing: CGFloat = 7
    static let chevronSlot: CGFloat = 12
}

struct LiveRexHostHeader: View {
    let title: String
    let symbolName: String
    let isCollapsed: Bool
    let newSessionHelp: String
    let canCreateSession: Bool
    let onToggle: () -> Void
    let onNewSession: () -> Void

    @State private var isHovered = false

    var body: some View {
        let buttonSide = K9TextScale.shared.scaled(22)

        Button(action: onToggle) {
            HStack(spacing: LiveRexHostMetrics.spacing) {
                Image(systemName: symbolName)
                    .font(.k9Icon(13, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                    .frame(width: LiveRexHostMetrics.iconSlot)
                    .accessibilityHidden(true)

                Text(verbatim: title)
                    .font(.k9(.caption, weight: .semibold))
                    .foregroundStyle(isHovered ? Color.primary : K9TextColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(title)

                Spacer(minLength: 0)

                Color.clear
                    .frame(width: buttonSide, height: 1)

                Image(systemName: "chevron.right")
                    .font(.k9Icon(9, weight: .bold))
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                    .foregroundStyle(isHovered ? K9TextColor.secondary : K9TextColor.tertiary)
                    .frame(width: LiveRexHostMetrics.chevronSlot)
                    .help(isCollapsed ? String(localized: "Expand") : String(localized: "Collapse"))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, LiveRexHostMetrics.horizontalPadding)
            .frame(height: K9TextScale.shared.scaled(28))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? 0.06 : 0))
            )
            .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(isCollapsed ? String(localized: "Collapsed") : String(localized: "Expanded"))
        .accessibilityAddTraits(.isHeader)
        .overlay(alignment: .trailing) {
            LiveRexPaneToolButton(
                symbolName: "plus.rectangle.on.rectangle",
                help: newSessionHelp,
                ink: .primary,
                restingOpacity: 0.5,
                side: buttonSide,
                action: onNewSession
            )
            .disabled(!canCreateSession)
            .padding(
                .trailing,
                LiveRexHostMetrics.horizontalPadding + LiveRexHostMetrics.chevronSlot + LiveRexHostMetrics.spacing
            )
        }
        .animation(K9Motion.hoverEase, value: isHovered)
        .onHover { isHovered = $0 }
    }
}

struct LiveRexHostStatusRow: View {
    enum Kind: Equatable {
        case connecting
        case note(String)
        case problem(String)
    }

    let kind: Kind
    var onRetry: (() -> Void)? = nil

    var body: some View {
        content
            .padding(.horizontal, LiveRexHostMetrics.horizontalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .connecting:
            let side = K9TextScale.shared.scaled(12)
            HStack(spacing: LiveRexHostMetrics.spacing) {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(side / 16)
                    .frame(width: side, height: side)
                    .frame(width: LiveRexHostMetrics.iconSlot)
                Text("Connecting…")
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.secondary)
            }
            .accessibilityElement(children: .combine)
        case .note(let text):
            Text(text)
                .font(.k9(.meta))
                .foregroundStyle(K9TextColor.tertiary)
                .padding(.leading, LiveRexHostMetrics.iconSlot + LiveRexHostMetrics.spacing)
        case .problem(let message):
            HStack(alignment: .firstTextBaseline, spacing: LiveRexHostMetrics.spacing) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.k9Icon(11, weight: .medium))
                    .foregroundStyle(K9Hue.amber.symbolColor)
                    .frame(width: LiveRexHostMetrics.iconSlot)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(message)
                        .font(.k9(.meta))
                        .foregroundStyle(K9TextColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let onRetry {
                        Button(action: onRetry) {
                            K9ActionButtonLabel(
                                title: String(localized: "Retry"),
                                symbolName: "arrow.clockwise",
                                textStyle: .meta
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
    }
}

extension K9RemoteHostPhase {
    var liveRexProblemMessage: String? {
        switch self {
        case .connecting, .sessions, .empty:
            return nil
        case .unreachable(let reason):
            switch reason {
            case .noAnswer:
                return String(localized: "No answer. Check that this Mac and the host are on the same network or VPN, and that Rex is running on the host.")
            case .hostNotFound:
                return String(localized: "Couldn't find this host. Check this Mac's network or VPN first, then the host's address in Rex.")
            case .untrustedCertificate:
                return String(localized: "Certificate not trusted, so K9 did not connect. Check this host's address in Rex.")
            case .notRex:
                return String(localized: "Something answered, but it is not a Rex server. Check this host's address in Rex.")
            case .localNetworkDenied:
                return String(localized: "macOS is keeping K9 off the local network. Allow K9 in System Settings > Privacy & Security > Local Network, then retry.")
            case .sessionsUnavailable:
                return String(localized: "Connected, but K9 couldn't load this host's sessions. Retry, or update Rex on this host.")
            }
        case .denied:
            return String(localized: "This host refused the connection. Check its Rex access settings, then retry.")
        case .incompatible:
            return String(localized: "Rex on this host uses an API version K9 can't work with. Update Rex on this host, or update K9.")
        case .unsupported:
            return String(localized: "K9 can't use this kind of address. Add an http or https address for this host in Rex.")
        }
    }

    var liveRexAllowsRetry: Bool {
        switch self {
        case .unreachable, .denied, .incompatible:
            return true
        case .connecting, .sessions, .empty, .unsupported:
            return false
        }
    }
}
