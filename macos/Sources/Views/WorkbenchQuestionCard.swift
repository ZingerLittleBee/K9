import SwiftUI

struct WorkbenchQuestionCard: View {
    @Bindable var store: K9Store
    let question: WorkbenchQuestion
    let sessionId: String
    let disabledReason: String?
    let isSending: Bool
    let isPrimaryAsk: Bool
    var compact: Bool = false
    var onOpenView: ((String, WorkbenchTaskView) -> Void)?
    var onWriteOwn: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @State private var isEditing = false
    @State private var submittingOption: Int?

    private static let viewLinkScheme = "k9view"

    private var canAnswer: Bool {
        disabledReason == nil && !isSending
    }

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
        K9Card(padding: K9Layout.raisedInset) {
            HStack(alignment: .center, spacing: 8) {
                K9StatusBadge(
                    text: question.isOpen ? String(localized: "Waiting for You") : String(localized: "Changing Your Answer"),
                    tone: question.isOpen ? .amber : .gray,
                    symbolName: question.isOpen ? nil : "pencil",
                    tintsText: question.isOpen
                )
                .fixedSize()
                Spacer(minLength: 4)
                dismissButton
            }
            Text(question.title)
                .font(.k9(.body, weight: .semibold))
                .foregroundStyle(K9TextColor.primary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 6)
            if let note = question.note {
                Text(note)
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            if !question.items.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(question.items.enumerated()), id: \.offset) { index, item in
                        itemRow(item, index: index)
                    }
                }
                .padding(.top, 14)
            }
            if let guidance {
                Text(guidance)
                    .font(.k9(.caption))
                    .foregroundStyle(K9TextColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
            }
            answerRow
                .padding(.top, 14)
        }
        .padding(.horizontal, -K9Layout.raisedInset)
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

    private var answerRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 8) {
                writeOwnButton
                Spacer(minLength: 16)
                optionButtons
            }
            VStack(alignment: .leading, spacing: 10) {
                K9FlowLayout(spacing: 8, lineSpacing: 8, lineAlignment: .trailing) {
                    optionButtons
                }
                writeOwnButton
            }
        }
    }

    private var optionButtons: some View {
        ForEach(orderedOptions, id: \.offset) { index, option in
            optionButton(option, index: index)
        }
    }

    @ViewBuilder
    private var writeOwnButton: some View {
        if let onWriteOwn {
            K9TextButton(
                title: String(localized: "Write My Own"),
                disabledReason: disabledReason,
                action: onWriteOwn
            )
            .disabled(!canAnswer)
        }
    }

    private var recommendedOption: Int? {
        question.options.firstIndex(where: \.isRecommended)
    }

    private var orderedOptions: [(offset: Int, element: WorkbenchQuestionOption)] {
        let options = Array(question.options.enumerated())
        return options.filter { $0.offset != recommendedOption } + options.filter { $0.offset == recommendedOption }
    }

    private var guidance: String? {
        guard !question.items.isEmpty else { return question.reason }
        guard let reason = question.reason else {
            return String(localized: "Points you don't mark count as accepted.")
        }
        return String(localized: "Points you don't mark count as accepted. \(reason)")
    }

    private var dismissButton: some View {
        K9IconButton(
            symbolName: "xmark",
            label: question.isOpen ? String(localized: "Close Question") : String(localized: "Keep My Answer"),
            size: .compact,
            disabledReason: disabledReason
        ) {
            if question.isOpen {
                Task { await store.closeWorkbenchQuestion(question.id, in: sessionId) }
            } else {
                stopEditing()
            }
        }
        .disabled(question.isOpen && !canAnswer)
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
                itemText(item)
                    .font(.k9(compact ? .caption : .body))
                    .foregroundStyle(K9TextColor.primary)
                    .tint(K9TextColor.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Toggle(isOn: marking(index)) {
                    Text(String(localized: "workbench.question.change", defaultValue: "Change"))
                        .font(.k9(.caption, weight: .medium))
                }
                .toggleStyle(WorkbenchChangeToggleStyle())
                .controlSize(.small)
                .k9Disabled(disabledReason, when: isSending)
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
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .k9InputSurface(radius: K9Radius.block)
                    .padding(.leading, 22)
                    .transition(.opacity)
            }
        }
    }

    private func itemText(_ item: WorkbenchQuestionItem) -> Text {
        let text = Text(WorkbenchReportText.inline(item.text))
        guard let view = item.view, question.taskId != nil, onOpenView != nil,
              let url = URL(string: "\(Self.viewLinkScheme):\(view.rawValue)")
        else { return text }
        var link = AttributedString(Self.unbroken(Self.linkTitle(for: view) + " "))
        link.link = url
        let chevron = Text(Image(systemName: "chevron.right"))
            .font(.k9Icon(K9IconSize.link, weight: .semibold))
            .foregroundStyle(K9TextColor.tertiary)
        return text + Text(verbatim: "  ") + Text(link).fontWeight(.medium) + chevron
    }

    private static func unbroken(_ text: String) -> String {
        text.replacingOccurrences(of: " ", with: "\u{00A0}").map(String.init).joined(separator: "\u{2060}")
    }

    private static func linkTitle(for view: WorkbenchTaskView) -> String {
        switch view {
        case .result: return String(localized: "See the Report")
        case .screenshots: return String(localized: "See the Screenshot")
        case .changes: return String(localized: "See the Changes")
        case .chat: return String(localized: "See the Conversation")
        }
    }

    @ViewBuilder
    private func optionButton(_ option: WorkbenchQuestionOption, index: Int) -> some View {
        let isFilled = isPrimaryAsk && index == recommendedOption
        let button = Button {
            answer(index)
        } label: {
            K9ActionButtonLabel(
                title: option.label,
                weight: isFilled ? .semibold : .medium,
                isLoading: isSending && submittingOption == index
            )
        }
        .controlSize(.small)
        .k9Disabled(disabledReason, when: isSending)
        if isFilled {
            button.buttonStyle(.k9Primary)
        } else {
            button.buttonStyle(.k9Filled)
        }
    }

    private var resolvedRow: some View {
        let isAnswered = question.state == "answered"
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: isAnswered ? "checkmark.circle.fill" : "minus.circle")
                .font(.k9Icon(K9IconSize.compact, weight: .semibold))
                .foregroundStyle(isAnswered ? K9Hue.green.symbolColor : K9TextColor.secondary)
                .k9IconSlot(14)
                .accessibilityHidden(true)
            Text(resolvedText)
                .font(.k9(.caption))
                .foregroundStyle(K9TextColor.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if isAnswered {
                K9TextButton(
                    title: String(localized: "Change Answer"),
                    disabledReason: disabledReason,
                    action: startEditing
                )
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
        submittingOption = index
        Task {
            if await store.sendWorkbenchMessage(outgoing, to: sessionId) {
                isEditing = false
            }
            submittingOption = nil
        }
    }
}

private struct WorkbenchChangeToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(alignment: .center, spacing: 5) {
                if configuration.isOn {
                    Image(systemName: "checkmark")
                        .font(.k9Icon(K9IconSize.mini, weight: .bold))
                }
                configuration.label
            }
        }
        .buttonStyle(.k9Filled)
    }
}
