import SwiftUI

/// Question card docked above the composer instead of a modal sheet: the
/// agent pauses on ask_user_question and the user picks options or writes a
/// custom answer right in the chat, like DeepSeek Harness.
struct UserQuestionGlassView: View {
    @EnvironmentObject private var model: AppModel
    let prompt: UserQuestionPrompt

    @State private var selected: [String: Set<String>] = [:]
    @State private var custom: [String: String] = [:]
    @State private var didSubmit = false

    private var hasAnyAnswer: Bool {
        prompt.items.contains { answer(for: $0) != nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            Rectangle()
                .fill(GlassTheme.border.opacity(0.8))
                .frame(height: 1)

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(prompt.items) { item in
                        questionCard(item)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 10)
            }
            .frame(maxHeight: 280)
            .clipped()

            Rectangle()
                .fill(GlassTheme.border.opacity(0.8))
                .frame(height: 1)

            footer
        }
        .glassPanel(cornerRadius: 22, tint: 0.30, border: GlassTheme.border)
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle().fill(.ultraThinMaterial)
                Circle().fill(GlassTheme.accent.opacity(0.11))
                Circle().strokeBorder(GlassTheme.border, lineWidth: 0.5)
                Image(systemName: "questionmark.bubble.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(GlassTheme.accent)
            }
            .frame(width: 29, height: 29)

            VStack(alignment: .leading, spacing: 1) {
                Text("Вопрос от Melon")
                    .font(.glass(12.5, .semibold))
                    .foregroundStyle(GlassTheme.text)
                Text("Ответ нужен агенту, чтобы продолжить")
                    .font(.glass(10))
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            GlassBadge(
                text: prompt.items.count == 1 ? "1 вопрос" : "\(prompt.items.count) вопроса",
                color: GlassTheme.accent,
                mono: true
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(hasAnyAnswer ? "Ответы готовы к отправке" : "Выберите вариант или впишите свой ответ")
                .font(.glass(10.5))
                .foregroundStyle(GlassTheme.tertiary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 8)

            GlassPillButton(title: "Пропустить", icon: "forward.end", kind: .glass, compact: true) {
                submit(skip: true)
            }
            .help("Не отвечать и дать агенту продолжить")

            GlassPillButton(
                title: "Ответить",
                icon: "arrow.up",
                kind: .accent,
                compact: true,
                isEnabled: hasAnyAnswer
            ) {
                submit(skip: false)
            }
            .help("Отправить ответ агенту")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func questionCard(_ item: UserQuestionItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let header = item.header, !header.isEmpty {
                Text(header.uppercased())
                    .font(.glassMono(10, .semibold))
                    .tracking(1.1)
                    .foregroundStyle(GlassTheme.accent.opacity(0.9))
            }

            Text(item.question)
                .font(.glass(13, .medium))
                .foregroundStyle(GlassTheme.text)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)

            if !item.options.isEmpty {
                VStack(spacing: 5) {
                    ForEach(item.options) { option in
                        optionRow(item: item, option: option)
                    }
                }
            }

            TextField(
                item.options.isEmpty ? "Ваш ответ…" : "Свой ответ (необязательно)",
                text: customBinding(for: item.id),
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.glass(12))
            .foregroundStyle(GlassTheme.text)
            .tint(GlassTheme.accent)
            .lineLimit(1...4)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(GlassTheme.codeTint.opacity(0.48))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(GlassTheme.border, lineWidth: 0.5)
            )
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(GlassTheme.glassTint.opacity(0.34))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(GlassTheme.border, lineWidth: 0.5)
        )
    }

    private func optionRow(item: UserQuestionItem, option: UserQuestionOption) -> some View {
        let isSelected = selected[item.id]?.contains(option.label) ?? false
        return Button {
            toggle(item, option)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: selectionIcon(item: item, selected: isSelected))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isSelected ? GlassTheme.accent : GlassTheme.tertiary)
                    .padding(.top, 0.5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.label)
                        .font(.glass(12, .medium))
                        .foregroundStyle(GlassTheme.text)
                        .multilineTextAlignment(.leading)
                    if let detail = option.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.glass(10.5))
                            .foregroundStyle(GlassTheme.secondary)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.white.opacity(0.025))
                    if isSelected {
                        RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.ultraThinMaterial)
                        RoundedRectangle(cornerRadius: 11, style: .continuous).fill(GlassTheme.accent.opacity(0.10))
                        RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.04))
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(isSelected ? GlassTheme.accent.opacity(0.34) : GlassTheme.border.opacity(0.8), lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(option.detail ?? option.label)
    }

    private func selectionIcon(item: UserQuestionItem, selected isSelected: Bool) -> String {
        if item.multiSelect {
            return isSelected ? "checkmark.square.fill" : "square"
        }
        return isSelected ? "largecircle.fill.circle" : "circle"
    }

    private func toggle(_ item: UserQuestionItem, _ option: UserQuestionOption) {
        var set = selected[item.id] ?? []
        if item.multiSelect {
            if set.contains(option.label) {
                set.remove(option.label)
            } else {
                set.insert(option.label)
            }
            selected[item.id] = set
        } else {
            selected[item.id] = [option.label]
            custom[item.id] = ""
        }
    }

    private func customBinding(for id: String) -> Binding<String> {
        Binding(
            get: { custom[id] ?? "" },
            set: { custom[id] = $0 }
        )
    }

    private func answer(for item: UserQuestionItem) -> Any? {
        let chosen = selected[item.id] ?? []
        let customText = (custom[item.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if item.multiSelect {
            var labels = item.options.filter { chosen.contains($0.label) }.map(\.label)
            if !customText.isEmpty { labels.append(customText) }
            return labels.isEmpty ? nil : labels
        }
        if let label = item.options.first(where: { chosen.contains($0.label) })?.label {
            return label
        }
        if !customText.isEmpty { return customText }
        return nil
    }

    private func submit(skip: Bool) {
        guard !didSubmit else { return }
        didSubmit = true
        if skip {
            model.skipPendingQuestion()
            return
        }
        var answers: [String: Any] = [:]
        for item in prompt.items {
            if let value = answer(for: item) {
                answers[item.id] = value
            }
        }
        model.answerQuestions(answers)
    }
}
