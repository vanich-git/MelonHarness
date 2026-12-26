import SwiftUI

/// Compact two-level model picker like FreeMilk: Melon API models are always
/// reachable at the top, below them every custom provider is listed by name
/// and opens its own model list with a reasoning-effort switch.
///
/// Every page is laid out with fixed row heights and an explicit content
/// height, so the popover always fits its content: switching pages resizes
/// the popover instead of clipping the list.
struct ModelPickerPopover: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let setsDefault: Bool
    var subagent: Bool = false
    var onSelect: (() -> Void)? = nil

    @State private var page: Page
    @State private var manualID: String = ""

    private enum Page: Equatable {
        case root
        case melon
        case provider(UUID)
    }

    static let width: CGFloat = 360
    private static let modelRowHeight: CGFloat = 32
    private static let providerRowHeight: CGFloat = 46
    private static let rootFreeRowHeight: CGFloat = 56
    private static let subagentRowHeight: CGFloat = 44
    private static let dividerHeight: CGFloat = 9
    private static let sectionLabelHeight: CGFloat = 24
    private static let headerHeight: CGFloat = 50
    private static let effortPickerHeight: CGFloat = 42
    private static let effortBottomGap: CGFloat = 14
    private static let effortFooterHeight: CGFloat = dividerHeight + sectionLabelHeight + effortPickerHeight + effortBottomGap
    private static let emptyRowHeight: CGFloat = 56
    private static let manualRowHeight: CGFloat = 46
    private static let maxHeight: CGFloat = 480

    init(setsDefault: Bool, subagent: Bool = false, onSelect: (() -> Void)? = nil) {
        self.setsDefault = setsDefault
        self.subagent = subagent
        self.onSelect = onSelect
        let raw = LaunchOptions.current.openModelPickerPage
        if raw == "free" {
            _page = State(initialValue: .melon)
        } else if let raw, raw.hasPrefix("provider:"),
                  let id = UUID(uuidString: String(raw.dropFirst("provider:".count))) {
            _page = State(initialValue: .provider(id))
        } else {
            _page = State(initialValue: .root)
        }
    }

    private let providerOrder = [
        "Anthropic", "OpenAI", "DeepSeek", "Google", "Z.ai", "Moonshot", "Qwen", "Mistral", "Minimax", "xAI", "Meta"
    ]

    private func rank(_ provider: String) -> Int {
        providerOrder.firstIndex(of: provider) ?? providerOrder.count
    }

    private var providers: [ProviderProfile] {
        model.config.providers
    }

    private var chatModels: [ModelInfo] {
        model.config.models.filter(\.isChatLikely)
    }

    private var freeModels: [ModelInfo] {
        chatModels.filter { !$0.isThirsty }.sorted { lhs, rhs in
            let lr = rank(lhs.provider)
            let rr = rank(rhs.provider)
            if lr != rr { return lr < rr }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }

    private var thirstyModels: [ModelInfo] {
        chatModels.filter(\.isThirsty).sorted { lhs, rhs in
            let lr = rank(lhs.provider)
            let rr = rank(rhs.provider)
            if lr != rr { return lr < rr }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }

    private var selectedSelection: ModelSelection {
        if subagent {
            let configured = model.config.subagentModel.trimmingCharacters(in: .whitespacesAndNewlines)
            if configured.isEmpty {
                return ModelSelection(providerID: nil, modelID: "")
            }
            return ModelSelection(
                providerID: model.resolvedProviderID(model.config.subagentProviderID, modelID: configured),
                modelID: configured
            )
        }
        if setsDefault || model.activeThreadIndex == nil { return model.defaultModelSelection }
        return model.currentModelSelection
    }

    // MARK: Sizing

    private func rowsHeight(_ count: Int, pitch: CGFloat) -> CGFloat {
        guard count > 0 else { return 0 }
        return CGFloat(count) * pitch
    }

    private var rootNaturalHeight: CGFloat {
        var height: CGFloat = 4 + Self.rootFreeRowHeight
        if providers.isEmpty {
            height += Self.dividerHeight + Self.emptyRowHeight
        } else {
            height += Self.dividerHeight + rowsHeight(providers.count, pitch: Self.providerRowHeight)
        }
        if subagent {
            height += Self.dividerHeight + Self.subagentRowHeight
        }
        return height + 4
    }

    private var rootHeight: CGFloat {
        min(Self.maxHeight, rootNaturalHeight)
    }

    private func listScrollContentHeight(models: [ModelInfo], showThirsty: Bool, manual: Bool) -> CGFloat {
        var height: CGFloat = 2 + 2
        height += models.isEmpty
            ? Self.emptyRowHeight
            : rowsHeight(models.count, pitch: Self.modelRowHeight)
        if manual {
            height += Self.manualRowHeight
        }
        if showThirsty, !thirstyModels.isEmpty {
            height += Self.dividerHeight
                + Self.sectionLabelHeight
                + rowsHeight(thirstyModels.count, pitch: Self.modelRowHeight)
        }
        return height
    }

    private func listHeight(models: [ModelInfo], showThirsty: Bool, manual: Bool = false) -> CGFloat {
        min(
            Self.maxHeight,
            Self.headerHeight
                + listScrollContentHeight(models: models, showThirsty: showThirsty, manual: manual)
                + Self.effortFooterHeight
        )
    }

    private var pageHeight: CGFloat {
        switch page {
        case .root:
            return rootHeight
        case .melon:
            return listHeight(models: freeModels, showThirsty: true, manual: true)
        case .provider(let id):
            let models = providers.first(where: { $0.id == id }).map(providerChatModels) ?? []
            return listHeight(models: models, showThirsty: false, manual: false)
        }
    }

    // MARK: Body

    var body: some View {
        VStack(spacing: 0) {
            switch page {
            case .root:
                rootContent
            case .melon:
                listContent(title: "Бесплатные модели", models: freeModels, showThirsty: true, manual: true, provider: nil)
            case .provider(let id):
                if let provider = providers.first(where: { $0.id == id }) {
                    listContent(
                        title: provider.name,
                        models: providerChatModels(provider),
                        showThirsty: false,
                        manual: false,
                        provider: provider
                    )
                } else {
                    listContent(title: "Провайдер", models: [], showThirsty: false, manual: false, provider: nil)
                }
            }
        }
        .frame(width: Self.width, height: pageHeight, alignment: .top)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(GlassTheme.surface.opacity(0.97))
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.5)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 24, x: 0, y: 12)
        .preferredColorScheme(.dark)
    }

    // MARK: Root menu

    private var rootContent: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                Button {
                    page = .melon
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Бесплатные модели")
                                .font(.glass(14, .semibold))
                                .foregroundStyle(GlassTheme.text)
                            Text(melonSubtitle)
                                .font(.glass(11.5))
                                .foregroundStyle(GlassTheme.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(GlassTheme.tertiary)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: Self.rootFreeRowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                divider
                    .padding(.vertical, 4)

                if providers.isEmpty {
                    HStack(spacing: 8) {
                        Text("Пользовательские провайдеры не добавлены")
                            .font(.glass(11.5))
                            .foregroundStyle(GlassTheme.tertiary)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: Self.emptyRowHeight, alignment: .leading)
                } else {
                    ForEach(providers) { provider in
                        Button {
                            page = .provider(provider.id)
                        } label: {
                            rootProviderRow(provider)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if subagent {
                    divider
                        .padding(.vertical, 4)
                    Button {
                        pickInherited()
                    } label: {
                        subagentInheritRow
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
        .frame(height: rootHeight)
    }

    private var melonSubtitle: String {
        let selection = selectedSelection
        if selection.providerID == nil, !selection.modelID.isEmpty {
            return model.modelInfo(for: selection).title
        }
        if subagent, model.config.subagentModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "как у чата · \(model.defaultModelInfo.title)"
        }
        return "Модели Melon API · \(model.defaultModelInfo.title)"
    }

    private func rootProviderRow(_ provider: ProviderProfile) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.name)
                    .font(.glass(13.5, .medium))
                    .foregroundStyle(GlassTheme.text)
                    .lineLimit(1)
                Text(providerSubtitle(provider))
                    .font(.glass(11))
                    .foregroundStyle(GlassTheme.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if selectedSelection.providerID == provider.id, !selectedSelection.modelID.isEmpty {
                Image(systemName: "checkmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(GlassTheme.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(GlassTheme.tertiary)
        }
        .padding(.horizontal, 16)
        .frame(height: Self.providerRowHeight)
        .contentShape(Rectangle())
    }

    private func providerSubtitle(_ provider: ProviderProfile) -> String {
        let enabled = provider.models.filter { $0.enabled && $0.isChatLikely }.count
        if selectedSelection.providerID == provider.id, !selectedSelection.modelID.isEmpty {
            return "\(model.modelInfo(for: selectedSelection).title) · выбрано \(enabled)"
        }
        if enabled == 0 {
            return provider.models.isEmpty ? "Модели не загружены" : "Модели не выбраны"
        }
        return "Моделей: \(enabled)"
    }

    private var subagentInheritRow: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Как у чата")
                    .font(.glass(13.5, .medium))
                    .foregroundStyle(GlassTheme.text)
                Text("Модель по умолчанию · \(model.defaultModelInfo.title)")
                    .font(.glass(11))
                    .foregroundStyle(GlassTheme.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if model.config.subagentModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Image(systemName: "checkmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(GlassTheme.secondary)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: Self.subagentRowHeight)
        .contentShape(Rectangle())
    }

    // MARK: Model list + effort

    private func providerChatModels(_ provider: ProviderProfile) -> [ModelInfo] {
        model.providerChatModels(provider)
    }

    private func isSelected(_ info: ModelInfo, provider: ProviderProfile?) -> Bool {
        let selection = selectedSelection
        guard !selection.modelID.isEmpty else { return false }
        return selection.modelID == info.id && selection.providerID == provider?.id
    }

    private func listContent(
        title: String,
        models: [ModelInfo],
        showThirsty: Bool,
        manual: Bool = false,
        provider: ProviderProfile?
    ) -> some View {
        let total = listHeight(models: models, showThirsty: showThirsty, manual: manual)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    page = .root
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(GlassTheme.secondary)
                        .frame(width: 30, height: 30)
                        .background {
                            ZStack {
                                Circle().fill(.ultraThinMaterial)
                                Circle().fill(Color.white.opacity(0.05))
                            }
                        }
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Назад")

                Spacer(minLength: 4)
                Text(title)
                    .font(.glass(14, .bold))
                    .foregroundStyle(GlassTheme.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Color.clear.frame(width: 30, height: 30)
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 8)
            .frame(height: Self.headerHeight)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    if models.isEmpty {
                        Text(provider == nil
                             ? "Моделей пока нет"
                             : "Модели не загружены или не выбраны. Откройте «Настройки → Провайдеры» и нажмите «Загрузить модели».")
                            .font(.glass(12))
                            .foregroundStyle(GlassTheme.tertiary)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 16)
                            .frame(minHeight: Self.emptyRowHeight, alignment: .leading)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(models) { info in
                                ModelPickerRow(info: info, selected: isSelected(info, provider: provider)) {
                                    pick(info.id, providerID: provider?.id)
                                }
                                .frame(height: Self.modelRowHeight)
                            }
                        }
                    }

                    if manual {
                        HStack(spacing: 8) {
                            TextField("ID модели вручную", text: $manualID)
                                .textFieldStyle(.plain)
                                .font(.glassMono(11))
                                .foregroundStyle(GlassTheme.text)
                                .tint(GlassTheme.accent)
                                .onSubmit { pick(manualID, providerID: nil) }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .background {
                                    Capsule().fill(GlassTheme.codeTint.opacity(0.48))
                                }
                                .clipShape(Capsule())
                                .overlay(Capsule().strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth))
                            GlassPillButton(
                                title: "Выбрать",
                                icon: "arrow.right",
                                kind: .accent,
                                compact: true,
                                isEnabled: !manualID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ) {
                                pick(manualID, providerID: nil)
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(height: Self.manualRowHeight)
                    }

                    if showThirsty, !thirstyModels.isEmpty {
                        divider
                            .padding(.vertical, 4)
                        sectionLabel("THIRSTY MODELS")
                        VStack(spacing: 0) {
                            ForEach(thirstyModels) { info in
                                ModelPickerRow(info: info, selected: isSelected(info, provider: nil)) {
                                    pick(info.id, providerID: nil)
                                }
                                .frame(height: Self.modelRowHeight)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(height: max(0, total - Self.headerHeight - Self.effortFooterHeight))

            divider
                .padding(.vertical, 4)

            sectionLabel("REASONING EFFORT")

            effortFooter(provider: provider)
                .padding(.horizontal, 16)
                .frame(height: Self.effortPickerHeight)

            Color.clear.frame(height: Self.effortBottomGap)
        }
        .frame(height: total, alignment: .top)
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.glassMono(10, .semibold))
            .tracking(1.2)
            .foregroundStyle(GlassTheme.tertiary)
            .padding(.horizontal, 16)
            .frame(height: Self.sectionLabelHeight, alignment: .center)
    }

    private func providerEffortTarget(_ provider: ProviderProfile) -> (modelID: String, effort: ReasoningEffort)? {
        let selection = selectedSelection
        if selection.providerID == provider.id,
           let model = provider.models.first(where: { $0.id == selection.modelID && $0.enabled }) {
            return (model.id, model.reasoningEffort)
        }
        if let first = providerChatModels(provider).first,
           let model = provider.models.first(where: { $0.id == first.id }) {
            return (model.id, model.reasoningEffort)
        }
        if let first = provider.models.first(where: \.enabled) {
            return (first.id, first.reasoningEffort)
        }
        return nil
    }

    @ViewBuilder
    private func effortFooter(provider: ProviderProfile?) -> some View {
        if let provider {
            let target = providerEffortTarget(provider)
            effortPicker(
                selected: target?.effort,
                isEnabled: target != nil
            ) { effort in
                guard let target else { return }
                model.setProviderModelReasoningEffort(
                    providerID: provider.id,
                    modelID: target.modelID,
                    effort: effort
                )
            }
        } else {
            effortPicker(selected: model.config.reasoningEffort, isEnabled: true) { effort in
                model.setReasoningEffort(effort)
            }
        }
    }

    private func effortPicker(
        selected: ReasoningEffort?,
        isEnabled: Bool,
        select: @escaping (ReasoningEffort) -> Void
    ) -> some View {
        HStack(spacing: 0) {
            ForEach(ReasoningEffort.allCases) { effort in
                let isSelected = selected == effort
                Button {
                    select(effort)
                } label: {
                    Text(effort.title)
                        .font(.glass(12.5, isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? GlassTheme.text : GlassTheme.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background {
                            if isSelected {
                                Capsule().fill(Color.white.opacity(0.10))
                                Capsule().strokeBorder(GlassTheme.border.opacity(0.8), lineWidth: 0.5)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!isEnabled)
            }
        }
        .padding(4)
        .background {
            ZStack {
                Capsule().fill(Color.white.opacity(0.055))
                Capsule().strokeBorder(GlassTheme.border.opacity(0.8), lineWidth: 0.5)
            }
        }
        .clipShape(Capsule())
        .opacity(isEnabled ? 1 : 0.45)
    }

    private var divider: some View {
        Rectangle()
            .fill(GlassTheme.hairline)
            .frame(height: 0.5)
            .padding(.horizontal, 14)
    }

    private func pick(_ rawID: String, providerID: UUID?) {
        let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        if subagent {
            model.setSubagentModel(id, providerID: providerID)
        } else {
            model.modelPickerSetsDefault = setsDefault
            model.chooseModel(id, providerID: providerID)
            model.modelPickerSetsDefault = false
        }
        onSelect?()
        dismiss()
    }

    private func pickInherited() {
        model.setSubagentModel("", providerID: nil)
        onSelect?()
        dismiss()
    }
}

private struct ModelPickerRow: View {
    let info: ModelInfo
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                ModelBrandIcon(model: info, size: 16)
                Text(info.title)
                    .font(.glass(13, .medium))
                    .foregroundStyle(GlassTheme.text)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(GlassTheme.secondary)
                }
            }
            .padding(.horizontal, 10)
            .frame(maxHeight: .infinity)
            .background {
                if hovering {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.055))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .onHover { hovering = $0 }
        .help(info.id)
    }
}

// MARK: - Limits, check-in & context popover

/// Popover of the bottle button in the composer: plan mode toggle, the rank
/// token limit bar, the daily Check In and the context page with Compact.
struct LimitsPopoverView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var model: AppModel

    @State private var page: Page = .limits

    private enum Page {
        case limits
        case context
    }

    private static let resetFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.dateFormat = "d MMM, HH:mm"
        return formatter
    }()

    private var windowTokens: Int {
        model.effectiveContextWindow(for: model.currentModelSelection)
    }

    private var usedTokens: Int {
        model.estimatedContextTokens
    }

    private var contextPercent: Int {
        guard windowTokens > 0 else { return 0 }
        return min(100, max(0, Int((Double(usedTokens) / Double(windowTokens)) * 100)))
    }

    private var compactAtTokens: Int {
        Int(Double(windowTokens) * 0.8)
    }

    var body: some View {
        Group {
            switch page {
            case .limits:
                limitsPage
            case .context:
                contextPage
            }
        }
        .padding(16)
        .frame(width: 360)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(GlassTheme.surface.opacity(0.97))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .glassHairline(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 24, x: 0, y: 12)
        .preferredColorScheme(.dark)
        .onAppear {
            if model.accountSession != nil, model.bonusStatus == nil, !model.bonusRefreshing {
                Task { await model.refreshAccountBonus() }
            }
        }
    }

    // MARK: Limits page

    private var limitsPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("Режим плана")
                    .font(.glass(13.5, .semibold))
                    .foregroundStyle(GlassTheme.text)
                Spacer(minLength: 8)
                GlassToggle(isOn: Binding(
                    get: { model.config.planMode },
                    set: { model.setPlanMode($0) }
                ))
            }

            divider

            limitsBlock

            divider

            checkInBlock

            divider

            Button {
                page = .context
            } label: {
                HStack(spacing: 8) {
                    Text("Контекст")
                        .font(.glass(13.5, .semibold))
                        .foregroundStyle(GlassTheme.text)
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(GlassTheme.tertiary)
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Информация о контексте и сжатие")
        }
    }

    @ViewBuilder
    private var limitsBlock: some View {
        if let bonus = model.bonusStatus {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text("Бонусные модели")
                        .font(.glass(12, .medium))
                        .foregroundStyle(GlassTheme.secondary)
                    Spacer(minLength: 6)
                    Text(percentTitle(bonus))
                        .font(.glassMono(13, .semibold))
                        .foregroundStyle(percentColor(bonus))
                }
                LimitBar(fraction: fraction(bonus), tint: percentColor(bonus))
                Text(tokenCaption(bonus))
                    .font(.glass(10.5))
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                if bonus.blocked, !bonus.blockedReason.isEmpty {
                    Text("Бонус приостановлен: \(bonus.blockedReason)")
                        .font(.glass(10.5))
                        .foregroundStyle(GlassTheme.red)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else if model.accountSession != nil {
            HStack(spacing: 8) {
                if model.bonusRefreshing { PulsingDots(width: 24) }
                Text(model.bonusRefreshing ? "Загружаю лимиты…" : "Лимиты ещё не загружены.")
                    .font(.glass(11.5))
                    .foregroundStyle(GlassTheme.secondary)
            }
        } else {
            Text("Войдите в аккаунт melon.su, чтобы видеть лимиты бонусных моделей.")
                .font(.glass(11))
                .foregroundStyle(GlassTheme.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var checkInBlock: some View {
        let checkedIn = model.bonusStatus?.checkedIn ?? false
        let signedIn = model.accountSession != nil
        return VStack(alignment: .leading, spacing: 7) {
            PopoverWideButton(
                title: model.checkInBusy ? "Отмечаю…" : "Чек Ин",
                kind: .accent,
                isEnabled: signedIn && !model.checkInBusy && !checkedIn
            ) {
                Task { await model.checkInAccount() }
            }
            if let error = model.bonusError, !error.isEmpty {
                Text(error)
                    .font(.glass(10.5))
                    .foregroundStyle(GlassTheme.red)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                resetCaption(checkedIn: checkedIn, now: context.date)
            }
        }
    }

    @ViewBuilder
    private func resetCaption(checkedIn: Bool, now: Date) -> some View {
        if let resetsAt = model.bonusStatus?.resetsAt {
            let remaining = resetsAt.timeIntervalSince(now)
            let time = Self.resetFormatter.string(from: resetsAt)
            if remaining > 0 {
                let countdown = Formatting.countdown(remaining)
                Text(checkedIn
                     ? "Сегодня отмечено · следующий чек-ин через \(countdown) · сброс \(time)"
                     : "Сброс через \(countdown) · \(time) · следующий чек-ин после сброса")
                    .font(.glass(10.5))
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Лимит сброшен · нажмите «Чек Ин»")
                    .font(.glass(10.5))
                    .foregroundStyle(GlassTheme.accent)
            }
        }
    }

    // MARK: Context page

    private var contextPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                GlassIconButton(icon: "chevron.left", size: 28, iconSize: 9.5, help: "Назад к лимитам") {
                    page = .limits
                }
                Text("Контекст")
                    .font(.glass(14, .semibold))
                    .foregroundStyle(GlassTheme.text)
                Spacer(minLength: 6)
            }

            HStack(alignment: .center, spacing: 14) {
                contextRing
                VStack(alignment: .leading, spacing: 5) {
                    Text("Сколько этого чата видит модель одновременно.")
                        .font(.glass(11.5))
                        .foregroundStyle(GlassTheme.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Когда окно заполняется, старые ходы обрезаются, остаётся последний.")
                        .font(.glass(11))
                        .foregroundStyle(GlassTheme.tertiary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(Formatting.tokens(usedTokens)) / \(Formatting.tokens(windowTokens)) токенов")
                        .font(.glassMono(11.5, .semibold))
                        .foregroundStyle(GlassTheme.text)
                }
            }

            HStack(alignment: .center, spacing: 8) {
                Text("Сжимается сам на \(Formatting.tokens(compactAtTokens))")
                    .font(.glass(10.5))
                    .foregroundStyle(GlassTheme.tertiary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                PopoverPillButton(title: "Компакт", kind: .accent) {
                    model.compactActiveThread()
                }
            }
        }
    }

    private var contextRing: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.10), lineWidth: 5)
            Circle()
                .trim(from: 0, to: CGFloat(contextPercent) / 100)
                .stroke(GlassTheme.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(contextPercent)%")
                .font(.glassMono(13, .semibold))
                .foregroundStyle(GlassTheme.text)
        }
        .frame(width: 62, height: 62)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: contextPercent)
    }

    // MARK: Helpers

    private var divider: some View {
        Rectangle()
            .fill(GlassTheme.hairline)
            .frame(height: 0.5)
    }

    private func fraction(_ bonus: BonusStatus) -> CGFloat {
        if bonus.unlimited { return 1 }
        guard bonus.limit > 0 else { return 0 }
        return min(1, max(0, CGFloat(Double(max(0, bonus.remaining)) / Double(bonus.limit))))
    }

    private func percentTitle(_ bonus: BonusStatus) -> String {
        if bonus.unlimited { return "∞" }
        guard bonus.limit > 0 else { return "—" }
        return "\(Int((fraction(bonus) * 100).rounded()))%"
    }

    private func percentColor(_ bonus: BonusStatus) -> Color {
        if bonus.blocked { return GlassTheme.red }
        if !bonus.unlimited, bonus.limit > 0 {
            if !bonus.checkedIn { return GlassTheme.secondary }
            return fraction(bonus) < 0.15 ? GlassTheme.red : GlassTheme.accent
        }
        return GlassTheme.accent
    }

    private func tokenCaption(_ bonus: BonusStatus) -> String {
        if bonus.unlimited {
            return "Израсходовано сегодня \(Formatting.tokens(max(0, bonus.used))) токенов · дневного лимита нет"
        }
        guard bonus.limit > 0 else { return "Дневной лимит токенов не выдан" }
        if !bonus.checkedIn {
            return "Чек Ин откроет лимит \(Formatting.tokens(bonus.limit)) токенов на сегодня"
        }
        var line = "Осталось \(Formatting.tokens(max(0, bonus.remaining))) из \(Formatting.tokens(bonus.limit)) токенов"
        if bonus.reserved > 0 { line += " · в резерве \(Formatting.tokens(bonus.reserved))" }
        return line
    }
}

// MARK: - Popover controls

/// Thin limit bar: the filled part is what is left of the rank token limit.
private struct LimitBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let fraction: CGFloat
    let tint: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule()
                    .fill(tint)
                    .frame(width: max(4, geometry.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 6)
        .glassHairline(Capsule())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: fraction)
    }
}

private struct PopoverWideButton: View {
    enum Kind {
        case accent
        case glass
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    var kind: Kind = .accent
    var isEnabled: Bool = true
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.glass(13, .semibold))
                .lineLimit(1)
        }
        .buttonStyle(PopoverWideButtonStyle(kind: kind, isEnabled: isEnabled, hovering: hovering && isEnabled, reduceMotion: reduceMotion))
        .disabled(!isEnabled)
        .onHover { hovering = $0 }
    }
}

private struct PopoverWideButtonStyle: ButtonStyle {
    let kind: PopoverWideButton.Kind
    let isEnabled: Bool
    let hovering: Bool
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background {
                Capsule().fill(fill(pressed: configuration.isPressed))
            }
            .clipShape(Capsule())
            .glassHairline(Capsule(), color: stroke)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: configuration.isPressed)
    }

    private var foreground: Color {
        switch kind {
        case .accent: return GlassTheme.accentInk
        case .glass: return hovering ? GlassTheme.text : GlassTheme.text.opacity(0.92)
        }
    }

    private var stroke: Color {
        switch kind {
        case .accent: return Color.white.opacity(0.14)
        case .glass: return hovering ? GlassTheme.hairlineStrong : GlassTheme.hairline
        }
    }

    private func fill(pressed: Bool) -> Color {
        switch kind {
        case .accent:
            if pressed { return GlassTheme.accent.opacity(0.86) }
            return hovering ? GlassTheme.accentHover : GlassTheme.accent
        case .glass:
            if pressed { return Color.white.opacity(0.16) }
            return Color.white.opacity(hovering ? 0.11 : 0.06)
        }
    }
}

private struct PopoverPillButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    enum Kind {
        case accent
        case glass
    }

    let title: String
    var kind: Kind = .accent
    var isEnabled: Bool = true
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.glass(12, .semibold))
                .lineLimit(1)
                .foregroundStyle(kind == .accent ? GlassTheme.accentInk : (hovering ? GlassTheme.text : GlassTheme.text.opacity(0.92)))
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background {
                    Capsule().fill(fill)
                }
                .clipShape(Capsule())
                .glassHairline(
                    Capsule(),
                    color: kind == .accent ? Color.white.opacity(0.14) : (hovering ? GlassTheme.hairlineStrong : GlassTheme.hairline)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
    }

    private var fill: Color {
        switch kind {
        case .accent: return hovering ? GlassTheme.accentHover : GlassTheme.accent
        case .glass: return Color.white.opacity(hovering ? 0.11 : 0.06)
        }
    }
}
