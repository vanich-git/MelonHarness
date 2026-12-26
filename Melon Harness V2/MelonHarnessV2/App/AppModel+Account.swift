import Foundation

// MARK: - Account sign-in (melon.su email OTP)

@MainActor
extension AppModel {
    /// Signed-in account profile; nil until the email code is verified.
    var accountUser: AccountUser? {
        accountSession?.user
    }

    /// Bonus models and the daily token limit of the signed-in account.
    var bonusStatus: BonusStatus? {
        accountSession?.bonus
    }

    /// The window shows the sign-in gate until the account session is restored.
    /// Demo and self-test launches start signed in (see `init`).
    var loginRequired: Bool {
        authPhase != .signedIn
    }

    // MARK: Bootstrap

    func restoreAccountSession() async {
        guard let stored = account.restore() else {
            accountSession = nil
            authPhase = .signedOut
            connectionState = config.apiKey.isEmpty ? .idle : .checking
            return
        }
        accountSession = stored
        authPhase = .signedIn
        if let key = stored.apiKey, !key.isEmpty {
            var changed = false
            if config.melonAPIKey != key {
                config.melonAPIKey = key
                changed = true
            }
            if isMelonProviderActive && config.apiKey != key {
                config.apiKey = key
                changed = true
            }
            if changed { save() }
        }
        await syncAccountState(silent: true)
    }

    /// Pulls the account profile, bonus models and daily token limit, makes
    /// sure the app has the account's API key and reloads the model catalog.
    func syncAccountState(silent: Bool = false) async {
        guard accountSession != nil else { return }
        do {
            let updated = try await account.fetchAccount(baseURL: config.melonBaseURL)
            accountSession = updated
            authError = nil
        } catch let error as AccountError where error.unauthorized {
            signOutLocally()
            authError = error.message
            return
        } catch {
            if !silent { accountNotice = Formatting.errorText(error) }
        }
        await resolveAccountAPIKey(silent: silent)
        if let bonus = accountSession?.bonus {
            if bonus.blocked, !bonus.blockedReason.isEmpty {
                accountNotice = "Бонусный доступ приостановлен: \(bonus.blockedReason)"
            } else if bonus.duplicateKeyRevoked {
                accountNotice = "Бонусный ключ отозван: ключ активен на другом устройстве."
            }
        }
        if isMelonProviderActive {
            if !config.apiKey.isEmpty {
                await refreshModels(silent: true)
            } else {
                connectionState = .idle
            }
        }
        mergeBonusModels()
    }

    /// Bonus models of the account profile are added to the catalog when
    /// `/models` does not list them yet, so they can be picked right away.
    private func mergeBonusModels() {
        guard isMelonProviderActive else { return }
        guard let names = accountSession?.bonus?.models, !names.isEmpty else { return }
        let existing = Set(config.models.map(\.id))
        let missing = names.filter { !existing.contains($0) }
        guard !missing.isEmpty else { return }
        config.models.append(contentsOf: missing.map { ModelInfo(id: $0, ownedBy: "bonus", isFallback: true) })
        save()
    }

    /// Uses the account's API key: an existing bonus key is revealed, a new
    /// bonus key is created when there is none, and any enabled token of the
    /// account is the last resort.
    private func resolveAccountAPIKey(silent: Bool) async {
        guard accountSession != nil else { return }
        if !config.apiKey.isEmpty, config.apiKey == accountSession?.apiKey {
            return
        }
        do {
            if let key = try await account.ensureAPIKey(baseURL: config.melonBaseURL) {
                config.melonAPIKey = key
                if isMelonProviderActive {
                    config.apiKey = key
                }
                accountSession = account.currentSession()
                save()
                if accountNotice == "Не удалось получить API-ключ аккаунта." { accountNotice = nil }
            } else {
                accountSession = account.currentSession()
                accountNotice = "Не удалось получить API-ключ аккаунта. Создайте бонусный ключ в кабинете melon.su."
            }
        } catch let error as AccountError where error.unauthorized {
            signOutLocally()
            authError = error.message
        } catch {
            accountSession = account.currentSession()
            accountNotice = Formatting.errorText(error)
        }
    }

    // MARK: Sign-in flow

    func requestEmailCode(email: String) async {
        let value = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.contains("@") else {
            authError = "Введите почту, указанную при регистрации на melon.su."
            return
        }
        guard !accountBusy else { return }
        accountBusy = true
        authError = nil
        defer { accountBusy = false }
        do {
            let challenge = try await account.startEmailOTP(email: value, baseURL: config.melonBaseURL)
            otpChallenge = challenge
            twoFactorChallenge = nil
            authPhase = .otpSent
        } catch {
            authError = Formatting.errorText(error)
        }
    }

    func resendEmailCode() async {
        guard let email = otpChallenge?.email else { return }
        otpChallenge = nil
        await requestEmailCode(email: email)
    }

    func verifyEmailCode(_ code: String) async {
        guard let challenge = otpChallenge else { return }
        let digits = code.filter(\.isNumber)
        guard digits.count == 6 else {
            authError = "Введите шестизначный код из письма."
            return
        }
        guard !accountBusy else { return }
        accountBusy = true
        authError = nil
        defer { accountBusy = false }
        do {
            let outcome = try await account.verifyEmailOTP(
                challengeID: challenge.challengeID,
                code: digits,
                baseURL: config.melonBaseURL
            )
            switch outcome {
            case .signedIn(let session):
                await completeSignIn(session)
            case .twoFactor(let challenge):
                twoFactorChallenge = challenge
                authPhase = .twoFactor
            case .passkeyOnly:
                authError = "Вход защищён passkey. Войдите на melon.su или отключите passkey в кабинете — затем повторите вход по почте."
            }
        } catch {
            authError = Formatting.errorText(error)
        }
    }

    func verifyTwoFactorCode(_ code: String) async {
        guard let flow = twoFactorChallenge else { return }
        let digits = code.filter(\.isNumber)
        guard digits.count == 6 else {
            authError = "Введите шестизначный код двухфакторной защиты."
            return
        }
        guard !accountBusy else { return }
        accountBusy = true
        authError = nil
        defer { accountBusy = false }
        do {
            let session = try await account.verifyTwoFactor(
                flowToken: flow.flowToken,
                code: digits,
                baseURL: config.melonBaseURL
            )
            await completeSignIn(session)
        } catch {
            authError = Formatting.errorText(error)
        }
    }

    /// Leaves the code or 2FA step and returns to the email field.
    func resetLogin() {
        otpChallenge = nil
        twoFactorChallenge = nil
        authError = nil
        accountBusy = false
        authPhase = .signedOut
    }

    func cancelTwoFactor() {
        twoFactorChallenge = nil
        authError = nil
        authPhase = otpChallenge == nil ? .signedOut : .otpSent
    }

    private func completeSignIn(_ session: AccountSession) async {
        accountSession = session
        otpChallenge = nil
        twoFactorChallenge = nil
        authError = nil
        accountNotice = nil
        bonusError = nil
        authPhase = .signedIn
        // The gateway key always comes from the signed-in account when the
        // built-in Melon gateway is active; a custom provider keeps its key.
        if isMelonProviderActive {
            config.apiKey = ""
            connectionState = .checking
        }
        save()
        await syncAccountState()
    }

    /// Confirms today's check-in: it opens the bonus models limit for the
    /// day. The server asks for a fresh Melon Shield proof (bonus_checkin).
    func checkInAccount() async {
        guard accountSession != nil, !checkInBusy else { return }
        checkInBusy = true
        bonusError = nil
        accountNotice = nil
        defer { checkInBusy = false }
        do {
            _ = try await account.checkInBonus(baseURL: config.melonBaseURL)
            accountSession = account.currentSession()
            if let bonus = accountSession?.bonus, bonus.blocked, !bonus.blockedReason.isEmpty {
                accountNotice = "Бонусный доступ приостановлен: \(bonus.blockedReason)"
            }
            if isMelonProviderActive && !config.apiKey.isEmpty {
                await refreshModels(silent: true)
            }
            mergeBonusModels()
        } catch let error as AccountError where error.unauthorized {
            bonusError = error.message
            signOutLocally()
        } catch {
            bonusError = Formatting.errorText(error)
        }
    }

    /// Coalesce rapid tool rounds. Refresh only the allowance, not the model
    /// catalog or the API key. Network failure leaves the last good value intact.
    func scheduleQuotaRefresh() {
        guard accountSession != nil, !demoMode else { return }
        quotaRefreshTask?.cancel()
        quotaRefreshTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            await self?.refreshFreeQuota()
        }
    }

    func refreshFreeQuota() async {
        guard let userID = accountSession?.user.id, !checkInBusy, !bonusRefreshing else { return }
        let endpoint = config.melonBaseURL
        let previous = bonusStatus?.updatedAt
        guard let bonus = try? await account.fetchBonus(baseURL: endpoint),
              !Task.isCancelled, accountSession?.user.id == userID,
              endpoint == config.melonBaseURL, previous == bonusStatus?.updatedAt else { return }
        // Publishing an unchanged allowance re-renders the whole window after
        // every tool round, which is visible while the model picker is open.
        let current = accountSession?.bonus
        if current?.limit == bonus.limit, current?.remaining == bonus.remaining,
           current?.used == bonus.used, current?.unlimited == bonus.unlimited {
            return
        }
        accountSession?.bonus = bonus
    }

    func refreshAccountBonus() async {
        guard accountSession != nil, !bonusRefreshing else { return }
        bonusRefreshing = true
        bonusError = nil
        defer { bonusRefreshing = false }
        do {
            let updated = try await account.fetchAccount(baseURL: config.melonBaseURL)
            accountSession = updated
            if let bonus = updated.bonus {
                if bonus.blocked, !bonus.blockedReason.isEmpty {
                    accountNotice = "Бонусный доступ приостановлен: \(bonus.blockedReason)"
                } else if bonus.duplicateKeyRevoked {
                    accountNotice = "Бонусный ключ отозван: ключ активен на другом устройстве."
                } else {
                    accountNotice = nil
                }
            }
            await resolveAccountAPIKey(silent: true)
            if isMelonProviderActive && !config.apiKey.isEmpty {
                await refreshModels(silent: true)
            }
            mergeBonusModels()
        } catch let error as AccountError where error.unauthorized {
            bonusError = error.message
            signOutLocally()
        } catch {
            bonusError = Formatting.errorText(error)
        }
    }

    func signOutAccount() async {
        if isAgentRunning { stopAgent() }
        await account.signOut(baseURL: config.melonBaseURL)
        signOutLocally()
        showToast("Вы вышли из аккаунта Melon API", kind: .info)
    }

    private func signOutLocally() {
        quotaRefreshTask?.cancel()
        quotaRefreshTask = nil
        account.clearStored()
        accountSession = nil
        otpChallenge = nil
        twoFactorChallenge = nil
        accountNotice = nil
        bonusError = nil
        authError = nil
        accountBusy = false
        bonusRefreshing = false
        let melonActive = isMelonProviderActive
        if melonActive && !config.apiKey.isEmpty {
            config.apiKey = ""
        }
        config.melonAPIKey = ""
        config.models.removeAll { $0.ownedBy == "bonus" && $0.isFallback }
        if melonActive {
            connectionState = .idle
        }
        save()
        authPhase = .signedOut
        showSettings = false
        showModelPicker = false
        modelPickerSetsDefault = false
    }
}
