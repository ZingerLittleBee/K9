import SwiftUI

struct WorkbenchQuestionCard: View {
    @Bindable var store: K9Store
    let question: WorkbenchQuestion
    let sessionId: String
    let canAnswer: Bool
    var compact: Bool = false
    var onOpenView: ((String, WorkbenchTaskView) -> Void)?
    var onWriteOwn: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @State private var isEditing = false

    private static let viewLinkScheme = "k9view"

    private var draft: [Int: String] {
        store.workbenchQuestionDrafts[question.id] ?? [:]
    }

    var body: some View {
        if question.isOpen || isEditing {
            card
        } else {
            resolvedRow
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(question.isOpen ? String(localized: "Waiting for you") : String(localized: "Changing your answer"))
                    .font(.k9(.meta, weight: .semibold))
                    .foregroundStyle(question.isOpen ? K9Hue.amber.textColor : K9TextColor.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(question.isOpen ? K9Hue.amber.softFillColor : K9Surface.subtleFill(colorScheme))
                    )
                    .fixedSize()
                Text(question.title)
                    .font(.k9(.body, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                dismissButton
            }
            if let note = question.note {
                Text(note)
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
            }
            if !question.items.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(question.items.enumerated()), id: \.offset) { index, item in
                        itemRow(item, index: index)
                    }
                }
                .padding(.top, 12)
            }
            if let guidance {
                Text(guidance)
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
            }
            K9FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(orderedOptions, id: \.offset) { index, option in
                    optionButton(option, index: index)
                }
                if let onWriteOwn {
                    Button(String(localized: "Write my own…"), action: onWriteOwn)
                        .buttonStyle(.plain)
                        .font(.k9(.caption, weight: .medium))
                        .foregroundStyle(K9TextColor.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                        .disabled(!canAnswer)
                }
            }
            .padding(.top, 12)
        }
        .padding(.horizontal, compact ? 12 : 14)
        .padding(.vertical, compact ? 11 : 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: K9Radius.sheet, style: .continuous)
                .fill(K9Surface.cardFill(colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: K9Radius.sheet, style: .continuous)
                .strokeBorder(K9Surface.hairlineBorder(colorScheme), lineWidth: 0.5)
        )
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == Self.viewLinkScheme,
                  let view = WorkbenchTaskView(rawValue: String(url.absoluteString.dropFirst(Self.viewLinkScheme.count + 1))),
                  let taskId = question.taskId
            else {
                openURL(url)
                return .handled
            }
            onOpenView?(taskId, view)
            return .handled
        })
    }

    private var orderedOptions: [(offset: Int, element: WorkbenchQuestionOption)] {
        let options = Array(question.options.enumerated())
        return options.filter(\.element.isRecommended) + options.filter { !$0.element.isRecommended }
    }

    private var guidance: String? {
        let rule = question.items.isEmpty ? nil : String(localized: "Points you don't mark count as accepted.")
        guard let rule, let reason = question.reason else { return rule ?? question.reason }
        return rule.hasSuffix("。") ? rule + reason : "\(rule) \(reason)"
    }

    private var dismissButton: some View {
        let help = question.isOpen ? String(localized: "This no longer needs an answer") : String(localized: "Keep my answer")
        return Button {
            if question.isOpen {
                Task { await store.closeWorkbenchQuestion(question.id, in: sessionId) }
            } else {
                stopEditing()
            }
        } label: {
            Image(systemName: "xmark")
                .font(.k9Icon(10, weight: .semibold))
                .foregroundStyle(K9TextColor.tertiary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canAnswer)
        .help(help)
        .accessibilityLabel(help)
    }

    private func itemRow(_ item: WorkbenchQuestionItem, index: Int) -> some View {
        let isMarked = draft[index] != nil
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(String(index + 1))
                    .font(.k9(.caption))
                    .monospacedDigit()
                    .foregroundStyle(K9TextColor.tertiary)
                    .frame(minWidth: 12, alignment: .trailing)
                Text(itemText(item))
                    .font(.k9(compact ? .caption : .body))
                    .foregroundStyle(Color.primary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Toggle(isOn: marking(index)) {
                    Text(String(localized: "Change it"))
                        .font(.k9(.caption, weight: .medium))
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .disabled(!canAnswer)
                .fixedSize()
                .accessibilityLabel(String(localized: "Change point \(String(index + 1))"))
            }
            if isMarked {
                TextField(
                    "",
                    text: note(index),
                    prompt: Text(String(localized: "What should change? You can leave this empty.")).foregroundStyle(K9TextColor.tertiary),
                    axis: .vertical
                )
                    .textFieldStyle(.plain)
                    .font(.k9(.caption))
                    .lineLimit(1...4)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                            .fill(K9Surface.inputFill(colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: K9Radius.control, style: .continuous)
                            .strokeBorder(K9Surface.strongBorder(colorScheme), lineWidth: 0.5)
                    )
                    .padding(.leading, 22)
                    .transition(.opacity)
            }
        }
    }

    private func itemText(_ item: WorkbenchQuestionItem) -> AttributedString {
        var text = WorkbenchReportText.inline(item.text)
        guard let view = item.view, question.taskId != nil, onOpenView != nil,
              let url = URL(string: "\(Self.viewLinkScheme):\(view.rawValue)")
        else { return text }
        var link = AttributedString(Self.unbroken(Self.linkTitle(for: view)))
        link.link = url
        text.append(AttributedString(" "))
        text.append(link)
        return text
    }

    private static func unbroken(_ text: String) -> String {
        text.replacingOccurrences(of: " ", with: "\u{00A0}").map(String.init).joined(separator: "\u{2060}")
    }

    private static func linkTitle(for view: WorkbenchTaskView) -> String {
        switch view {
        case .result: return String(localized: "See the report")
        case .screenshots: return String(localized: "See the screenshot")
        case .changes: return String(localized: "See the changes")
        case .chat: return String(localized: "See the chat")
        }
    }

    @ViewBuilder
    private func optionButton(_ option: WorkbenchQuestionOption, index: Int) -> some View {
        let button = Button {
            answer(index)
        } label: {
            Text(option.label)
                .font(.k9(.caption, weight: .medium))
                .lineLimit(1)
        }
        .controlSize(.regular)
        .disabled(!canAnswer)
        if option.isRecommended {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }

    private var resolvedRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: question.state == "answered" ? "checkmark" : "minus")
                .font(.k9Icon(10, weight: .semibold))
                .foregroundStyle(K9TextColor.tertiary)
                .frame(width: 14)
            Text(resolvedText)
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if question.state == "answered" {
                Button(String(localized: "Change answer"), action: startEditing)
                    .buttonStyle(.link)
                    .font(.k9(.caption, weight: .medium))
                    .disabled(!canAnswer)
                    .fixedSize()
            }
            Spacer(minLength: 0)
        }
    }

    private var resolvedText: String {
        switch question.state {
        case "answered": return String(localized: "Answered: \(question.title)")
        case "superseded": return String(localized: "Replaced by a newer question: \(question.title)")
        default: return String(localized: "No longer needs an answer: \(question.title)")
        }
    }

    private func marking(_ index: Int) -> Binding<Bool> {
        Binding(
            get: { draft[index] != nil },
            set: { isOn in
                withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
                    store.workbenchQuestionDrafts[question.id, default: [:]][index] = isOn ? "" : nil
                }
            }
        )
    }

    private func note(_ index: Int) -> Binding<String> {
        Binding(
            get: { draft[index] ?? "" },
            set: { store.workbenchQuestionDrafts[question.id, default: [:]][index] = $0 }
        )
    }

    private func startEditing() {
        let changes = question.answer?.changes ?? []
        store.workbenchQuestionDrafts[question.id] = Dictionary(changes.map { ($0.item, $0.note) }, uniquingKeysWith: { _, last in last })
        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
            isEditing = true
        }
    }

    private func stopEditing() {
        store.workbenchQuestionDrafts[question.id] = nil
        withAnimation(K9Motion.revealSpring(reduceMotion: reduceMotion)) {
            isEditing = false
        }
    }

    private func answer(_ index: Int) {
        let changes = draft.keys.sorted().map { item in
            WorkbenchQuestionChange(
                item: item,
                note: (draft[item] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        let lines = changes.map { change in
            change.note.isEmpty
                ? String(localized: "Change point \(String(change.item + 1))")
                : String(localized: "Change point \(String(change.item + 1)): \(change.note)")
        }
        let outgoing = WorkbenchOutgoing(
            text: ([question.options[index].label] + lines).joined(separator: "\n"),
            taskIds: [],
            reply: WorkbenchReply(questionId: question.id, option: index, changes: changes)
        )
        Task {
            if await store.sendWorkbenchMessage(outgoing, to: sessionId) {
                isEditing = false
            }
        }
    }
}
