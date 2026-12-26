import SwiftUI

/// Full-window sign-in gate: Melon Harness is usable only after signing in
/// with the email of a melon.su account. The code comes by mail; after
/// the sign-in the app pulls the account's bonus models, daily token limit
/// and API key.
struct LoginGlassView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var model: AppModel

    @State private var email: String = ""
    @State private var code: String = ""
    @State private var twoFactorCode: String = ""
    @State private var agreed: Bool = false
    @State private var hoveredField: Field?
    @State private var consentHovering = false
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case email
        case code
        case twoFactor
    }

    private enum InputStyle {
        case email
        case code
    }

    private var trimmedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isEmailValid: Bool {
        let value = trimmedEmail
        guard value.count >= 5, value.contains("@"), !value.contains(" ") else { return false }
        let parts = value.split(separator: "@")
        guard parts.count == 2 else { return false }
        let domain = parts[1]
        return domain.contains(".") && !domain.hasPrefix(".") && !domain.hasSuffix(".")
    }

    var body: some View {
        ZStack {
            AuroraGlassBackground()
            card
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: model.authPhase) { _, phase in
            switch phase {
            case .signedOut:
                code = ""
                twoFactorCode = ""
                focus = .email
            case .otpSent:
                email = model.otpChallenge?.email ?? email
                code = ""
                focus = .code
            case .twoFactor:
                twoFactorCode = ""
                focus = .twoFactor
            default:
                break
            }
        }
    }

    // MARK: - Card

    private var card: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                MelonMark(size: 64)

                Text("Melon Harness")
                    .font(.glass(24, .semibold))
                    .tracking(-0.5)
                    .foregroundStyle(GlassTheme.text)

                Text("Вход в аккаунт")
                    .font(.glass(13))
                    .foregroundStyle(GlassTheme.secondary)
            }
            .padding(.top, 28)
            .padding(.bottom, 20)

            VStack(alignment: .leading, spacing: 12) {
                phaseContent
                if let error = model.authError, !error.isEmpty {
                    errorRow(error)
                }
                if let error = model.authError, error.contains("passkey") {
                    GateWideButton(title: "Открыть melon.su", kind: .glass) {
                        model.openExternal("https://melon.su/sign-in")
                    }
                }
            }
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity, alignment: .leading)

            footer
                .padding(.top, 18)
                .padding(.bottom, 4)
        }
        .frame(width: 420)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(GlassTheme.surface.opacity(0.94))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .glassHairline(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .shadow(color: .black.opacity(0.5), radius: 34, x: 0, y: 18)
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch model.authPhase {
        case .checking:
            HStack(spacing: 9) {
                PulsingDots()
                Text("Проверяю сессию…")
                    .font(.glass(12.5))
                    .foregroundStyle(GlassTheme.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        case .signedOut:
            emailStep
        case .otpSent:
            codeStep
        case .twoFactor:
            twoFactorStep
        case .signedIn:
            EmptyView()
        }
    }

    // MARK: - Steps

    private var emailStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            input(placeholder: "you@example.com", text: $email, field: .email, style: .email)
                .onSubmit { requestCode() }

            consentRow

            GateWideButton(
                title: model.accountBusy ? "Отправляю код…" : "Войти",
                kind: .accent,
                isEnabled: !model.accountBusy && isEmailValid && agreed
            ) {
                requestCode()
            }

            HStack(spacing: 5) {
                Text("Нет аккаунта?")
                    .font(.glass(11.5))
                    .foregroundStyle(GlassTheme.secondary)
                Button("Регистрация на melon.su") {
                    model.openExternal("https://melon.su/sign-up")
                }
                .buttonStyle(.plain)
                .font(.glass(11.5, .medium))
                .foregroundStyle(GlassTheme.accent)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 2)
        }
    }

    private var codeStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "envelope.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(GlassTheme.accent)
                Text(model.otpChallenge?.email ?? email)
                    .font(.glassMono(11.5, .medium))
                    .foregroundStyle(GlassTheme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Button("Изменить") {
                    email = model.otpChallenge?.email ?? email
                    model.resetLogin()
                }
                .buttonStyle(.plain)
                .font(.glass(11, .medium))
                .foregroundStyle(GlassTheme.secondary)
                .help("Указать другую почту")
            }

            input(placeholder: "000000", text: $code, field: .code, style: .code)
                .onSubmit { submitCode() }

            GateWideButton(
                title: model.accountBusy ? "Проверяю код…" : "Войти",
                kind: .accent,
                isEnabled: !model.accountBusy && code.count == 6
            ) {
                submitCode()
            }

            resendRow
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var resendRow: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let available = model.otpChallenge?.resendAvailableAt ?? .distantPast
            let remaining = max(0, Int(ceil(available.timeIntervalSince(context.date))))
            HStack(spacing: 6) {
                if remaining > 0 {
                    Text("Код можно запросить снова через \(remaining) с")
                        .font(.glass(11.5))
                        .foregroundStyle(GlassTheme.tertiary)
                } else {
                    Button("Отправить код ещё раз") {
                        Task { await model.resendEmailCode() }
                    }
                    .buttonStyle(.plain)
                    .font(.glass(11.5, .medium))
                    .foregroundStyle(model.accountBusy ? GlassTheme.tertiary : GlassTheme.accent)
                    .disabled(model.accountBusy)
                }
            }
            .padding(.top, 2)
        }
    }

    private var twoFactorStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Двухфакторная защита")
                .font(.glass(12, .semibold))
                .foregroundStyle(GlassTheme.text)

            input(placeholder: "000000", text: $twoFactorCode, field: .twoFactor, style: .code)
                .onSubmit { submitTwoFactor() }

            hint("Введите шестизначный код из приложения-аутентификатора.")

            GateWideButton(
                title: model.accountBusy ? "Проверяю…" : "Подтвердить",
                kind: .accent,
                isEnabled: !model.accountBusy && twoFactorCode.count == 6
            ) {
                submitTwoFactor()
            }

            GateWideButton(title: "Отмена", kind: .glass) {
                model.cancelTwoFactor()
            }
        }
    }

    private var footer: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.fill")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(GlassTheme.tertiary)
                .padding(.top, 1)
            Text("Сессия хранится только на этом Mac. После входа подтягиваются бонусные модели, их дневной лимит токенов и ключ аккаунта.")
                .font(.glass(10.5))
                .foregroundStyle(GlassTheme.tertiary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
    }

    // MARK: - Consent

    private var consentRow: some View {
        Button {
            agreed.toggle()
        } label: {
            HStack(alignment: .top, spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(checkboxFill)
                    if agreed {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(GlassTheme.accentInk)
                    }
                }
                .frame(width: 18, height: 18)
                .glassHairline(
                    RoundedRectangle(cornerRadius: 6, style: .continuous),
                    color: agreed ? Color.white.opacity(0.16) : GlassTheme.hairline
                )
                .scaleEffect(consentHovering ? 1.06 : 1)

                Text("Я согласен с условиями и политикой конфиденциальности melon.su")
                    .font(.glass(11))
                    .foregroundStyle(GlassTheme.secondary)
                    .multilineTextAlignment(.leading)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { consentHovering = $0 }
        .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.8), value: agreed)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: consentHovering)
        .accessibilityLabel("Согласие с условиями")
        .accessibilityValue(agreed ? "Включено" : "Выключено")
    }

    private var checkboxFill: Color {
        if agreed {
            return consentHovering ? GlassTheme.accentHover : GlassTheme.accent
        }
        return Color.white.opacity(consentHovering ? 0.18 : 0.10)
    }

    // MARK: - Pieces

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.glass(11))
            .foregroundStyle(GlassTheme.tertiary)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func isInvalid(_ field: Field) -> Bool {
        guard model.authError != nil else { return false }
        switch field {
        case .email: return model.authPhase == .signedOut
        case .code: return model.authPhase == .otpSent
        case .twoFactor: return model.authPhase == .twoFactor
        }
    }

    private func inputFill(field: Field, text: String) -> Color {
        let focused = focus == field
        let hovered = hoveredField == field
        if isInvalid(field) {
            return GlassTheme.red.opacity(focused ? 0.20 : (hovered ? 0.16 : 0.12))
        }
        if model.accountBusy { return Color.white.opacity(0.04) }
        if focused { return GlassTheme.accent.opacity(hovered ? 0.18 : 0.14) }
        if hovered { return Color.white.opacity(0.10) }
        if !text.isEmpty { return Color.white.opacity(0.08) }
        return Color.white.opacity(0.055)
    }

    private func inputStroke(field: Field) -> Color {
        if isInvalid(field) { return GlassTheme.red.opacity(0.22) }
        if focus == field, !model.accountBusy { return GlassTheme.accent.opacity(0.24) }
        if hoveredField == field { return GlassTheme.hairlineStrong }
        return GlassTheme.hairline
    }

    private func inputGlow(field: Field) -> Color {
        if isInvalid(field) { return GlassTheme.red.opacity(0.22) }
        if focus == field, !model.accountBusy { return GlassTheme.accent.opacity(0.22) }
        return .clear
    }

    private func input(
        placeholder: String,
        text: Binding<String>,
        field: Field,
        style: InputStyle
    ) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(style == .code ? .glassMono(21, .semibold) : .glass(13.5))
            .tracking(style == .code ? 10 : 0)
            .multilineTextAlignment(style == .code ? .center : .leading)
            .foregroundStyle(GlassTheme.text)
            .tint(GlassTheme.accent)
            .focused($focus, equals: field)
            .disabled(model.accountBusy)
            .onChange(of: text.wrappedValue) { _, newValue in
                if style == .code {
                    let digits = String(newValue.filter(\.isNumber).prefix(6))
                    if digits != newValue { text.wrappedValue = digits }
                }
                if style == .email, model.authError != nil {
                    model.authError = nil
                }
            }
            .padding(.horizontal, style == .code ? 16 : 18)
            .padding(.vertical, style == .code ? 11 : 13)
            .frame(maxWidth: .infinity)
            .background {
                Capsule().fill(inputFill(field: field, text: text.wrappedValue))
            }
            .clipShape(Capsule())
            .glassHairline(Capsule(), color: inputStroke(field: field))
            .shadow(color: inputGlow(field: field), radius: 10)
            .contentShape(Capsule())
            .onHover { inside in
                if inside {
                    hoveredField = field
                } else if hoveredField == field {
                    hoveredField = nil
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: focus)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hoveredField)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: model.accountBusy)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: model.authError)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: text.wrappedValue.isEmpty)
    }

    private func errorRow(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(GlassTheme.red)
                .padding(.top, 1)
            Text(message)
                .font(.glass(11.5))
                .foregroundStyle(GlassTheme.red)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassHairline(RoundedRectangle(cornerRadius: 12, style: .continuous), color: GlassTheme.red.opacity(0.16))
    }

    // MARK: - Actions

    private func requestCode() {
        guard !model.accountBusy, isEmailValid, agreed else { return }
        Task { await model.requestEmailCode(email: trimmedEmail) }
    }

    private func submitCode() {
        guard !model.accountBusy else { return }
        Task { await model.verifyEmailCode(code) }
    }

    private func submitTwoFactor() {
        guard !model.accountBusy else { return }
        Task { await model.verifyTwoFactorCode(twoFactorCode) }
    }
}

// MARK: - Wide pill button

/// Full-width pill button without an outline: accent for the main action,
/// glass for secondary ones. Has normal, hover, pressed and disabled states.
private struct GateWideButton: View {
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
                .font(.glass(13.5, .semibold))
                .lineLimit(1)
        }
        .buttonStyle(GateWideButtonStyle(kind: kind, isEnabled: isEnabled, hovering: hovering && isEnabled, reduceMotion: reduceMotion))
        .disabled(!isEnabled)
        .onHover { hovering = $0 }
    }
}

private struct GateWideButtonStyle: ButtonStyle {
    let kind: GateWideButton.Kind
    let isEnabled: Bool
    let hovering: Bool
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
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
