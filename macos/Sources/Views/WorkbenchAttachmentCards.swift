import SwiftUI

struct WorkbenchAttachmentCards: View {
    let attachments: [WorkbenchAttachment]

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            ForEach(Array(attachments.enumerated()), id: \.offset) { _, attachment in
                WorkbenchAttachmentCard(attachment: attachment)
            }
        }
        .frame(maxWidth: 320, alignment: .trailing)
    }
}

private struct WorkbenchAttachmentCard: View {
    let attachment: WorkbenchAttachment

    @Environment(\.colorScheme) private var colorScheme
    @State private var isPreviewing = false
    @State private var isHovered = false

    private var title: String {
        attachment.filename ?? String(localized: "Pasted text")
    }

    var body: some View {
        Button {
            isPreviewing = true
        } label: {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: attachment.filename == nil ? "doc.plaintext" : "doc.text")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(K9TextColor.secondary)
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(String(localized: "\(attachment.lineCount) lines"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(K9Surface.subtleFill(colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.6) : K9Surface.hairlineBorder(colorScheme),
                        lineWidth: isHovered ? 1 : 0.5
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(String(localized: "Click to preview"))
        .popover(isPresented: $isPreviewing, arrowEdge: .top) {
            ScrollView {
                Text(attachment.content)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(width: 520, height: 320)
            .focusEffectDisabled()
        }
    }
}
