# SpecLoop record — настройки, провайдеры и выбор моделей

Дата: 2026-12-24
Задача: убрать двойной фон и янтарные иконки в окне «Настройки», сделать кнопку
«Чек ин», вернуть выбор модели субагентов, переделать провайдеров на
одновременную работу с Melon API и пользовательскими шлюзами (без кнопки
«Подключить», с загрузкой/выбором моделей, лимитами токенов и уровнем
рассуждений), показывать провайдеров по именам в окне выбора моделей.
Скилл: `specloop`.
Базлайн: `specs/settings-modal.md` (532 проверки, 2 ремонта, установленная
сборка `d2cd48fc…`). Режим: обычный (не strict); независимый ревьюер
недоступен — self-review. Ревизия VCS: `Melon Harness V2` не git-репозиторий.

## SPEC

### Цель
Единое плоское окно настроек на одном фоне с тонкими едва заметными рамками
как в чате; нейтральные иконки без янтарного акцента; рабочая кнопка «Чек ин»;
выбор модели субагентов; провайдеры как независимые всегда доступные шлюзы:
Melon API всегда показан и работает, пользовательские провайдеры перечислены
по именам в выборе моделей, их модели можно загрузить, выбрать и настроить
(вход/выход токенов, уровень рассуждений), выбор модели маршрутизирует запрос
в нужный шлюз без переключения/отключения остальных.

### Область и инварианты
- `Views/SettingsGlassView.swift`, `SettingsProvidersTab.swift`,
  `SettingsMCPTab.swift`, `GlassPluginsAndSettings.swift`, новый
  `SettingsStyle.swift`: визуальный стиль окна настроек.
- `Models/Models.swift`: `ProviderModelConfig`, расширение `ProviderProfile`,
  `ModelInfo.providerID/maxOutputTokens/reasoningEffort`, `ModelSelection`,
  `AppConfig.selectedProviderID/subagentProviderID`,
  `ChatThread.modelProviderID`, `SubagentRun.modelProviderID`.
- `App/AppModel*.swift`: маршрутизация по провайдеру, загрузка моделей,
  миграция старых конфигов, субагенты.
- `Services/MelonClient.swift`: параметр `maxTokens` для `streamChat`.
- `Views/ModelPickerPopover.swift`: Melon API + провайдеры по именам, страница
  провайдера с моделями и переключением reasoning effort, режим субагента.
- V1 и `/Volumes/Z Slim/New API` не изменяются.

### Требования (стабильные ID)
- **R-01 Один фон и тонкие рамки.** Внутри модального окна «Настройки» нет
  вложенных `glassPanel`/material-карточек: общий фон окна один, панели и
  строки — прозрачные/едва заметные с `GlassTheme.hairline` 0.5; поля ввода без
  второго material-слоя. Все иконки в окне настроек (шапка, меню, аккаунт,
  провайдеры, MCP, плагины, ядро, навыки) нейтральные (`secondary`/`text`), без
  `GlassTheme.accent`.
- **R-02 Чек ин.** В «Аккаунт» кнопка называется «Чек ин» и вызывает
  `checkInAccount()`; недоступна во время запроса и если уже отмечено.
- **R-03 Модель субагентов.** В «Общие → Интерфейс» модель субагентов
  выбирается из списка (включая «Как у чата» и модели провайдеров), а не только
  вручную; выбор сохраняется (`subagentModel` + `subagentProviderID`) и
  используется субагентом для маршрутизации запроса.
- **R-04 Провайдеры всегда включены.** Добавление пользовательского провайдера
  сразу сохраняет его и загружает модели (кнопка «Загрузить модели» есть в
  карточке и в редакторе); кнопки «Подключить» нет. Выбор модели провайдера не
  меняет `config.baseURL`/`config.apiKey` Melon API, не сбрасывает
  `connectionState` Melon API и не отключает другие провайдеры/их модели.
  `MelonClient` для запроса выбирается по выбранной модели/провайдеру.
  Старый конфиг с `baseURL` пользовательского шлюза мигрирует: базовый URL и
  ключ Melon API возвращаются из `melonAPIKey`, провайдер сохраняется.
- **R-05 Настройка моделей провайдера.** После загрузки `/models` модели
  сохраняются в `ProviderProfile.models`; в редакторе провайдера можно
  включать/выключать каждую модель, задавать лимит входных токенов
  (`contextWindow`), лимит выходных токенов (`maxOutputTokens`) и уровень
  рассуждений (`reasoningEffort`), повторная загрузка сохраняет настройки
  существующих моделей. Значения применяются в запросах: окно контекста и
  авто-сжатие, `max_tokens` в `streamChat`, `reasoning_effort`.
- **R-06 Окно выбора моделей.** В корне всегда есть «Бесплатные модели»
  (Melon API) и ниже — каждый пользовательский провайдер по имени; нажатие на
  имя открывает страницу моделей провайдера с переключателем reasoning effort
  (для выбранной/первой доступной модели провайдера). Melon API-модели остаются
  в списке при выбранном провайдере; выбор провайдерской модели сохраняет
  `providerID` и не конфликтует с одинаковыми ID моделей Melon API. В режиме
  субагента доступен пункт «Как у чата».
- **R-07 Проверки, установка, документация.** Сборка без предупреждений Swift;
  `ci.sh` (build + self-test + browser 19/19); `ui-smoke`; обновлённые
  self-test проверки (провайдеры, маршрутизация, миграция, субагенты, MCP,
  настройки), скриншоты всех вкладок настроек и окна выбора моделей; установка,
  `codesign`, `cmp`; README/лог/отчёт.

### Вне рамок
- OAuth-редактор MCP, отдельные API-протоколы кроме OpenAI-совместимых,
  переключение модели внутри уже открытого чата без её выбора пользователем,
  notarization и удалённый CI.

### Критерии приёмки
1. R-01…R-06 подтверждены кодом, self-test и/или скриншотами.
2. `Scripts/ci.sh`: build PASS, self-test ≥ 532 (0 провалов), browser 19/19,
   `CI passed`; `Scripts/ui-smoke.sh` PASS.
3. Скриншоты настроек (все вкладки) и окна выбора моделей с провайдерами
   визуально подтверждают один фон, тонкие рамки, нейтральные иконки,
   отсутствие кнопки «Подключить».
4. Приложение установлено в `/Applications/Melon Harness.app`, подпись валидна,
   `cmp` с `dist`, процесс запущен.
5. README, `Design/selftest-headless.log`, отчёт и запись обновлены.

### План проверок
- Обязательные: `Scripts/ci.sh`, `Scripts/ui-smoke.sh`, `codesign --verify
  --deep --strict`, `cmp` с `dist`, скриншоты.
- Дополнительные: новые/обновлённые проверки self-test (миграция, загрузка
  моделей провайдера, лимиты и reasoning effort, маршрутизация клиента,
  независимость Melon API и нескольких провайдеров, выбор субагента, MCP).

### Критерии завершения
SPECLOOP PASS при выполнении всех критериев на финальном состоянии.

## EVIDENCE

### Изменения по требованиям
| ID | Изменения | Файлы |
|---|---|---|
| R-01 | Один общий фон: убраны вложенные `glassPanel`/material; `settingsPanel`/`settingsRow`/`settingsField` с hairline 0.5; нейтральные `SettingsIconBadge`, иконки и выбор вкладки/языка без accent | `Views/SettingsStyle.swift`, `Views/SettingsGlassView.swift`, `Views/SettingsProvidersTab.swift`, `Views/SettingsMCPTab.swift`, `Views/GlassPluginsAndSettings.swift` |
| R-02 | Кнопка «Чек ин» вместо «Обновить бонус», действие `checkInAccount`, блокировка при запросе/отметке | `Views/SettingsGlassView.swift` |
| R-03 | Выбор модели субагентов из списка (Melon API, провайдеры, «Как у чата»); `subagentProviderID`, `SubagentRun.modelProviderID`, маршрутизация follow-up | `Views/SettingsGlassView.swift`, `Views/ModelPickerPopover.swift`, `Models/Models.swift`, `App/AppModel+ModelRouting.swift`, `App/AppModel+HostTools.swift`, `App/AppModel+SelfTest.swift` |
| R-04 | Провайдеры всегда доступны, без «Подключить»; `baseURL/apiKey` остаются Melon API; маршрутизация по `providerID`; авто-загрузка моделей при добавлении/запуске; миграция старого конфига; удаление не трогает других | `Models/Models.swift`, `App/AppModel+ModelRouting.swift`, `App/AppModel+Maintenance.swift`, `App/AppModel.swift`, `App/AppModel+Agent.swift`, `Views/SettingsProvidersTab.swift`, `App/AppModel+SelfTest.swift`, `App/AppModel+AuditChecks.swift` |
| R-05 | `ProviderProfile.models`, `ProviderModelConfig` (enabled/contextWindow/maxOutputTokens/reasoningEffort), редактор моделей с полями и переключателем; применение в контексте/`max_tokens`/`reasoning_effort`; нормализация выбора | `Models/Models.swift`, `App/AppModel+ModelRouting.swift`, `Services/MelonClient.swift`, `App/AppModel+Agent.swift`, `App/AppModel+HostTools.swift`, `Views/SettingsProvidersTab.swift`, `App/AppModel+SelfTest.swift` |
| R-06 | Корень выбора моделей: Melon API + провайдеры по именам; страница провайдера с моделями и reasoning effort; различение одинаковых ID по `providerID`; режим субагента | `Views/ModelPickerPopover.swift`, `App/AppModel+ModelRouting.swift`, `App/AppModel+SelfTest.swift` |
| R-07 | Сборка/CI/UI smoke, скриншоты, установка, документация; флаги `--provider-editor`, `--open-model-picker-page provider:<uuid>` | `README.md`, `Design/selftest-headless.log`, `Design/SETTINGS-PROVIDERS-2026-12-24.md`, `Design/screenshots/*`, `Support/V2Utilities.swift` |

### Результаты проверок (финальное состояние)
- `Scripts/ci.sh` (`DERIVED_DATA=/tmp/melon-harness-v2-build`): `BUILD SUCCEEDED`
  без предупреждений Swift (только ожидаемое `appintentsmetadataprocessor`),
  `Проверок: 553 · провалов: 0`, `SELF-TEST PASSED`, `BROWSER SELF-TEST PASSED`
  (19/19), `CI passed`.
- `Scripts/ui-smoke.sh`: `UI smoke passed: app is running`.
- Скриншоты (демо, seeded-провайдер): `Design/screenshots/settings-account.png`,
  `settings-general.png`, `settings-providers.png`,
  `settings-providers-editor.png`, `settings-plugins.png`, `settings-mcp.png`,
  `model-picker-providers.png`, `model-picker-provider-models.png`; визуально
  подтверждены один фон, тонкие рамки, нейтральные иконки, отсутствие кнопки
  «Подключить», список провайдеров по именам и страница моделей с reasoning
  effort.
- Установка: `/Applications/Melon Harness.app`; `codesign --verify --deep
  --strict` — OK; Authority Apple Development: ivankuprin22@icloud.com
  (3H37MHAJF9); Identifier `su.melon.harness.v2`; `cmp` с `dist` — совпадение
  (`2b19c4ccbb7d8638aea2bf37ab96b3382c2915000592121ac60e5aa9b748ad67`);
  процесс запущен (PID 84997).
- Swift-файлов новее бинарника `dist` нет.

### Отпечатки изменённых файлов (SHA-256, начало)
- `Models/Models.swift` — `13cdcf2f267b…`
- `App/AppModel.swift` — `8250555ead67…`
- `App/AppModel+ModelRouting.swift` — `2df3b51e9557…`
- `App/AppModel+Agent.swift` — `b06f3f12014a…`
- `App/AppModel+HostTools.swift` — `25f3c7ae7138…`
- `App/AppModel+Maintenance.swift` — `ea80c05665d6…`
- `App/AppModel+Account.swift` — `69bdef8b64fd…`
- `App/AppModel+SelfTest.swift` — `a0216a9f6a80…`
- `App/AppModel+AuditChecks.swift` — `7a41535bdd23…`
- `Services/MelonClient.swift` — `555129e00a8e…`
- `Views/ModelPickerPopover.swift` — `e962978994c4…`
- `Views/SettingsGlassView.swift` — `2207f2ae181b…`
- `Views/SettingsProvidersTab.swift` — `008afa5114cb…`
- `Views/SettingsMCPTab.swift` — `b842d9557d31…`
- `Views/SettingsStyle.swift` — `f6d7baf6ad96…`
- `Views/GlassPluginsAndSettings.swift` — `65b7e244fa39…`
- `Views/AgentsSidebarViews.swift` — `c9b640653d77…`
- `Support/V2Utilities.swift` — `0103d7af407b…`
- `README.md` — `5b0983e67d5a…`
- `Design/selftest-headless.log` — `f5ec5afa9600…`

### Неопределённости
- Живой Melon API и реальный пользовательский шлюз не проверялись (mock).
- Скриншот аккаунта без входа не показывает кнопку «Чек ин»; она проверена
  кодом и self-test аккаунта.

## REVIEW

Ревьюер: **self-review** (один агент; независимый контекст-ревьюер не
предоставлялся; strict не запрашивался). Проверены фактические файлы, вывод CI,
логи, скриншоты всех экранов, установка и подпись.

| ID | Статус | Подтверждение |
|---|---|---|
| R-01 | PASS | В настройках один `glassPanel` (внешний), внутренние панели `settingsPanel`/hairline; скриншоты 5 вкладок и редактора без двойного фона и янтарных иконок |
| R-02 | PASS | `SettingsGlassView`: кнопка «Чек ин» → `checkInAccount`, блокировка; self-test аккаунта (Чек Ин) зелёный |
| R-03 | PASS | Popover выбора субагента, `subagentProviderID`/`modelProviderID`; self-test «Модель субагентов выбирается из провайдера», «Субагент маршрутизируется…», R8 зелёные |
| R-04 | PASS | Нет кнопки «Подключить»; `SettingsProvidersTab` авто-загрузка; self-test: независимость Melon API, несколько провайдеров, удаление, миграция; скриншот списка провайдеров |
| R-05 | PASS | `ProviderModelConfig` и редактор моделей; self-test лимитов входа/выхода, reasoning effort, переключения уровня, сохранения при переименовании, автопереключения выбранной модели |
| R-06 | PASS | `ModelPickerPopover`: Melon API + провайдеры по именам, страница провайдера с моделями и effort; self-test одинаковых ID и доступных моделей; скриншоты `model-picker-providers.png` и `model-picker-provider-models.png` |
| R-07 | PASS | `CI passed` (553/553, 19/19), UI smoke PASS, скриншоты, установка/подпись/cmp PASS, README/лог/отчёт обновлены |

Критерии приёмки: все PASS. Открытых FAIL/BLOCKED нет.

## LOOP

Раунд 1 — DISCOVER/SPEC/BUILD: реализованы модели провайдеров, маршрутизация,
миграция, выбор моделей, настройки и документация; первый CI 551/551, 19/19.
Раунд 2 — REVIEW/REPAIR: исправлены выравнивание цели reasoning effort со
списком моделей и подпись числа моделей; перенесена миграция в
`reloadAfterRestore`; нейтрализованы оставшиеся янтарные акценты выбора
языка/демо-бейджа; кнопка закрытия редактора существующего провайдера названа
«Закрыть» — ремонтов: 3. Финальный CI 553/553, 19/19, UI smoke PASS,
скриншоты, установка и подпись подтверждены.
