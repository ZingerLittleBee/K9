import SwiftUI

struct ProjectDocumentChangesView: View {
    let old: String
    let new: String

    private enum Kind {
        case same
        case removed
        case added
        case gap
    }

    private struct Line: Identifiable {
        let id: Int
        let kind: Kind
        let text: String
    }

    private static let contextLines = 3

    var body: some View {
        if old == new {
            Text("No changes.")
                .font(.system(size: 12))
                .foregroundStyle(K9TextColor.tertiary)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Self.lines(old: old, new: new)) { line in
                        row(line)
                    }
                }
                .padding(.vertical, 8)
                .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder
    private func row(_ line: Line) -> some View {
        switch line.kind {
        case .gap:
            Text(line.text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(K9TextColor.tertiary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .same, .removed, .added:
            HStack(alignment: .top, spacing: 6) {
                Text(verbatim: sign(line.kind))
                    .frame(width: 10, alignment: .leading)
                Text(verbatim: line.text.isEmpty ? " " : line.text)
                    .strikethrough(line.kind == .removed)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(color(line.kind))
            .padding(.horizontal, 10)
            .padding(.vertical, 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(background(line.kind))
        }
    }

    private func sign(_ kind: Kind) -> String {
        switch kind {
        case .removed: return "-"
        case .added: return "+"
        case .same, .gap: return " "
        }
    }

    private func color(_ kind: Kind) -> Color {
        switch kind {
        case .removed: return K9Hue.red.textColor
        case .added: return K9Hue.green.textColor
        case .same, .gap: return K9TextColor.secondary
        }
    }

    private func background(_ kind: Kind) -> Color {
        switch kind {
        case .removed: return K9Hue.red.softFillColor.opacity(0.7)
        case .added: return K9Hue.green.softFillColor.opacity(0.7)
        case .same, .gap: return Color.clear
        }
    }

    private static func split(_ text: String) -> [String] {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
    }

    private static func lines(old: String, new: String) -> [Line] {
        let oldLines = split(old)
        let newLines = split(new)
        var removed: Set<Int> = []
        var inserted: Set<Int> = []
        for change in newLines.difference(from: oldLines) {
            switch change {
            case .remove(let offset, _, _):
                removed.insert(offset)
            case .insert(let offset, _, _):
                inserted.insert(offset)
            }
        }
        var entries: [(kind: Kind, text: String)] = []
        var oldIndex = 0
        var newIndex = 0
        while oldIndex < oldLines.count || newIndex < newLines.count {
            if oldIndex < oldLines.count, removed.contains(oldIndex) {
                entries.append((kind: .removed, text: oldLines[oldIndex]))
                oldIndex += 1
            } else if newIndex < newLines.count, inserted.contains(newIndex) {
                entries.append((kind: .added, text: newLines[newIndex]))
                newIndex += 1
            } else if oldIndex < oldLines.count, newIndex < newLines.count {
                entries.append((kind: .same, text: newLines[newIndex]))
                oldIndex += 1
                newIndex += 1
            } else {
                break
            }
        }
        var result: [Line] = []
        var run: [String] = []
        func flushRun() {
            if run.count > Self.contextLines * 2 + 1 {
                for text in run.prefix(Self.contextLines) {
                    result.append(Line(id: result.count, kind: .same, text: text))
                }
                let hidden = run.count - Self.contextLines * 2
                result.append(Line(
                    id: result.count,
                    kind: .gap,
                    text: String(localized: "\(String(hidden)) unchanged lines")
                ))
                for text in run.suffix(Self.contextLines) {
                    result.append(Line(id: result.count, kind: .same, text: text))
                }
            } else {
                for text in run {
                    result.append(Line(id: result.count, kind: .same, text: text))
                }
            }
            run.removeAll()
        }
        for entry in entries {
            if entry.kind == .same {
                run.append(entry.text)
            } else {
                flushRun()
                result.append(Line(id: result.count, kind: entry.kind, text: entry.text))
            }
        }
        flushRun()
        return result
    }
}
