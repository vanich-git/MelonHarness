# Запись изменений — упрощение окна «Настройки»

Дата: 2026-12-24
Задача: текст в настройках слишком технический и длинный, вёрстка слишком
плотная; упростить все настройки, сделать их красивыми и структурированными.
Предыдущая запись: `specs/settings-single-background.md` (556 проверок).
Ревизия VCS: не git-репозиторий.

## Цель

Все пять вкладок «Настроек» используют одну структуру: шапка вкладки (иконка,
название, одна короткая строка-подзаголовок), сгруппированные секции с
подписью, строки «название + короткая подсказка + один контрол» и свёрнутые
разделы «Дополнительно» для технических полей. Длинные абзацы, быстрый старт с
`curl`, технические пути, счётчики инструментов и дублирующие пояснения убраны.

## Область и инварианты

- `Views/SettingsStyle.swift`: новые общие компоненты `SettingsTabHeader`,
  `SettingsSection` (заголовок + hairline-панель), `SettingsRow`,
  `SettingsDisclosure` (свёрнутый блок, `framed: false` для вложенного
  использования), `SettingsDivider`. Внешний вид по-прежнему без заливок:
  одна общая подложка окна, hairline-рамки, нейтральные иконки.
- `Views/SettingsGlassView.swift`: «Аккаунт» и «Общие» пересобраны на новых
  компонентах; убраны быстрый старт, длинные примечания о приватности и
  ссылки (осталось две); Base URL, ручной ID модели и прокси — в свёрнутом
  «Дополнительно»; действия `checkInAccount`, `signOutAccount`, `resetLogin`,
  `saveIntegration`, `disconnectIntegration`, выбор модели и субагента,
  язык/уведомления/картинки/инструменты сохранены. Тост перенесён вниз
  области настроек, чтобы не перекрывать шапку вкладки.
- `Views/SettingsProvidersTab.swift`: компактные карточки провайдеров и
  редактор без длинных подсказок; у модели провайдера строка-сводка
  («вход · выход · уровень») и раскрытие по клику для лимитов и рассуждений;
  загрузка моделей, inline-ошибка, ручное добавление, сохранение/удаление без
  изменений.
- `Views/SettingsMCPTab.swift`: компактные список и форма; аргументы,
  окружение, токен и рабочая папка — в «Дополнительно»; CRUD и `mcp.json`
  без изменений.
- `Views/GlassPluginsAndSettings.swift`: шапка как у остальных вкладок,
  список возможностей с короткими описаниями вместо технических подписей
  манифеста, без чипов инструментов и нижних кнопок; навыки и установка
  сохранены.
- По отзыву: блок «Ядро DeepSeek Harness» из «Плагинов» убран; из шапки
  настроек и MCP убраны иконки открытия `harness.json` и `mcp.json`; в
  «Аккаунт» добавлен раздел «Пригласить друзей» с реферальными ссылками
  `referralURL` и `telegramReferralURL` из `/api/token/bonus` (копирование и
  открытие), self-test проверяет их загрузку.
- По второму отзыву: строка «Ядро DeepSeek Harness» убрана из правого
  сайдбара; листы обновления ядра и совместимости удалены из UI вместе с
  `Views/CoreGlassViews.swift`, `showCoreUpdateSheet`/`showCompatibilitySheet`
  и методами открытия; бейдж «Ядро» заменён на «Базовый»; упоминания ядра
  убраны из промпта, демо-чата, диагностики, подписи `.melonAPI`, матрицы
  совместимости, вывода `plugin_manager` и `Localizable.strings`.
- Поведение маршрутизации моделей, провайдеров, аккаунта, плагинов и MCP не
  менялось.

## Изменённые файлы

- `MelonHarnessV2/Views/SettingsStyle.swift`
- `MelonHarnessV2/Views/SettingsGlassView.swift`
- `MelonHarnessV2/Views/SettingsProvidersTab.swift`
- `MelonHarnessV2/Views/SettingsMCPTab.swift`
- `MelonHarnessV2/Views/GlassPluginsAndSettings.swift`
- `MelonHarnessV2/Views/GlassRootView.swift`
- `MelonHarnessV2/Views/RightBarViews.swift`
- `MelonHarnessV2/Views/CoreGlassViews.swift` (удалён)
- `MelonHarnessV2/App/AppModel.swift`
- `MelonHarnessV2/App/AppModel+Agent.swift`
- `MelonHarnessV2/App/AppModel+HostTools.swift`
- `MelonHarnessV2/App/AppModel+Maintenance.swift`
- `MelonHarnessV2/App/AppModel+Demo.swift`
- `MelonHarnessV2/App/AppModel+SelfTest.swift`
- `MelonHarnessV2/Models/Models.swift`
- `MelonHarnessV2/Support/HarnessCompatibility.swift`
- `MelonHarnessV2/Services/ToolExecutor.swift`
- `MelonHarnessV2/Services/RunCode.swift`
- `MelonHarnessV2/Services/ToolSchemas.swift`
- `MelonHarnessV2/Resources/en.lproj/Localizable.strings`
- `README.md`
- `Design/screenshots/settings-*.png`, `Design/selftest-headless.log`
- `Design/SETTINGS-SIMPLIFIED-2026-12-24.md`

## Проверки

- `Scripts/ci.sh` (`DERIVED_DATA=/tmp/melon-harness-v2-build`):
  `BUILD SUCCEEDED`, предупреждений Swift нет (только штатное сообщение
  `appintentsmetadataprocessor`), `Проверок: 557 · провалов: 0`,
  `SELF-TEST PASSED`, `BROWSER SELF-TEST PASSED` (19/19), `CI passed`.
- `Scripts/ui-smoke.sh`: `UI smoke passed: app is running`.
- Скриншоты финальной сборки: `Design/screenshots/settings-account.png`,
  `settings-account-referral.png`, `settings-general.png`,
  `settings-providers.png`, `settings-providers-editor.png`,
  `settings-plugins.png`, `settings-mcp.png`,
  `settings-provider-load-error.png` — проверены визуально: шапки вкладок
  единообразны, секции сгруппированы, длинных абзацев нет, блока ядра и
  файловых иконок нет, реферальные ссылки видны в аккаунте, тост внизу не
  перекрывает шапку; карточка проекта в правом сайдбаре без строки «Ядро
  DeepSeek Harness».
- Установка: `/Applications/Melon Harness.app`; `codesign --verify --deep
  --strict` — OK; Authority Apple Development: ivankuprin22@icloud.com
  (3H37MHAJF9); Identifier `su.melon.harness.v2`; `cmp` с `dist` — совпадение
  (`b4433b62b3749de875c853792d4bc3e29ef23d27ad6c3c66c6d6f25848cfe4c4`);
  процесс запущен (PID 17183); Swift-файлов новее бинарника `dist` нет.

## Отпечатки изменённых файлов (SHA-256, начало)

- `Views/GlassPluginsAndSettings.swift` — `00951aad6a19…`
- `Views/GlassRootView.swift` — `fe75e2ef38eb…`
- `Views/RightBarViews.swift` — `18237f5c2b65…`
- `Views/SettingsGlassView.swift` — `6e989ee0ed6f…`
- `App/AppModel.swift` — `b921eeb6e54d…`
- `App/AppModel+HostTools.swift` — `76466d727564…`
- `App/AppModel+Agent.swift` — `3ef417ec2262…`
- `App/AppModel+Maintenance.swift` — `664a19646c2d…`
- `App/AppModel+Demo.swift` — `ccf303988f3b…`
- `Models/Models.swift` — `d5c44bfa8bc4…`
- `Support/HarnessCompatibility.swift` — `8e73bc88f5e0…`
- `Services/ToolExecutor.swift` — `9fc1799ba381…`
- `Services/RunCode.swift` — `f5b5f9d07b9c…`
- `Services/ToolSchemas.swift` — `fa3e04095670…`
