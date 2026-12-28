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
        attachment.filename ?? String(localized: "Pasted Text")
    }

    var body: some View {
        Button {
            isPreviewing = true
        } label: {
            HStack(alignment: .center, spacing: 6) {
                Image(systemName: attachment.filename == nil ? "doc.plaintext" : "doc.text")
                    .font(.k9Icon(K9IconSize.compact, weight: .medium))
                    .foregroundStyle(K9TextColor.secondary)
                Text(title)
                    .font(.k9(.caption, weight: .medium))
                    .foregroundStyle(K9TextColor.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(String(localized: "\(attachment.lineCount) lines"))
                    .font(.k9(.meta))
                    .foregroundStyle(K9TextColor.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 28)
            .background(
                RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous)
                    .fill(isHovered ? K9Surface.hoverFill(colorScheme) : Color.clear)
            )
            .k9WellSurface()
            .contentShape(RoundedRectangle(cornerRadius: K9Radius.block, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(K9Motion.hoverEase) {
                isHovered = hovering
            }
        }
        .help(String(localized: "Click to preview."))
        .popover(isPresented: $isPreviewing, arrowEdge: .top) {
            ScrollView {
                Text(attachment.content)
                    .font(.k9(.meta, design: .monospaced))
                    .foregroundStyle(K9TextColor.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(width: 520, height: 320)
            .focusEffectDisabled()
        }
    }
}
