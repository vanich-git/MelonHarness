# Аудит Melon Harness V2 — глубокая проверка готовности к релизу

Дата: 2026-12-24. Режим: `specloop`, запись — `specs/release-readiness-audit-3.md`.
Предыдущие аудиты: `Design/AUDIT-2026-12-24-release-readiness.md`,
`Design/AUDIT-2026-12-24-release-readiness-2.md`.
Проверялась папка `Melon Harness V2`; V1 и `/Volumes/Z Slim/New API` не изменялись.
VCS: локальный проект не является git-репозиторием.

## Вердикт

**Готово к локальному выпуску на этом Mac.** Чистая сборка с нуля и все обязательные
проверки зелёные; найденные в аудите дефекты исправлены и покрыты регрессионными
проверками.

**Для публичного релиза на другие Mac требуется внешняя подготовка:** текущая сборка
подписана Apple Development (Gatekeeper её отклоняет: `spctl` — `rejected`), собрана
только под `arm64`, без hardened runtime и notarization; живой вход melon.su/API
проверялся только против mock; macOS 14–15 не запускались; удалённый CI и
Instruments-soak не выполнялись; нет LICENSE и DMG-установщика. Это ограничения
выпуска/инфраструктуры, а не незакрытые дефекты кода.

## Что проверено

- Всё дерево `MelonHarnessV2`: 116 Swift-файлов (~38 633 строки), `Resources`,
  `Support/Info.plist`, entitlements, `project.yml`, `Scripts/*` (сборка, CI,
  установка, запуск, UI smoke, mock-серверы), `.github/workflows/ci.yml`, README,
  существующие спеки и отчёты, `dist` и `/Applications/Melon Harness.app`.
- Подсистемы: модели/Codable и миграция провайдеров, хранилище и резервные копии,
  агентный цикл и контекст, субагенты и follow-up, инструменты и режимы доступа,
  `ToolExecutor`, MCP (stdio/HTTP/SSE/OAuth), LSP, IM/Telegram, расписания, team
  tasks, worktree, бандлы, браузер/Stagehand, PTY/JobManager/RunSession, `run_code`,
  аккаунт Melon/Keychain, настройки (аккаунт, общие, провайдеры, плагины, MCP),
  выбор моделей, редактор, markdown, композер, правая панель, топбар и окно,
  уведомления, локализация.
- Статические сканы по всему дереву: `try!`/`as!`/`fatalError`/force unwrap,
  `TODO/FIXME/placeholder`, `waitUntilExit`, синхронный ввод-вывод и `Task`,
  сеть/ATS/Keychain/права файлов, секреты и токены в репозитории/логе, устаревшие
  строки README/матрицы совместимости, ссылки на удалённые файлы (`CoreGlassViews`).
- Конфигурация поставки: `Info.plist`, entitlements, `codesign -dv`,
  `codesign --verify --deep --strict`, `lipo -info`, `spctl --assess`, `cmp` с `dist`,
  `plutil -lint`, `zsh -n`, синтаксис Python mock-серверов, mtime Swift относительно
  бинарника.

## Исправленные находки

1. **Base URL Melon API не доходил до аккаунта (F1).** `saveIntegration` обновлял
   только `config.baseURL`; `config.melonBaseURL` оставался старым, из-за чего
   `isMelonProviderActive` становился ложным, вход/бонусы/ключ аккаунта шли на
   старый адрес, а «Сохранить и проверить» и сброс Base URL расходились. Теперь
   сохраняются согласованно `baseURL`, `melonBaseURL` и `melonAPIKey`; экран
   «Общие» читает и сбрасывает `melonBaseURL`; добавлена проверка self-test
   «Base URL Melon API сохраняется в melonBaseURL, baseURL и melonAPIKey».
   Файлы: `App/AppModel.swift`, `Views/SettingsGlassView.swift`,
   `App/AppModel+SelfTest.swift`.

2. **Бандлы: HTTP-серверы, default-поля и выход из папки (F2).** `decodeBundle`
   требовал `command` даже для HTTP MCP-сервера (`url` без `command`), а
   синтезированный `Codable` у `PluginBundle`/`MarketplaceEntry` требовал поля
   `description`/`schema` несмотря на значения по умолчанию — минимальный
   `bundle.json` считался повреждённым. `remove_bundle` принимал id с `../` и мог
   удалить папку вне `bundles/`. Теперь `PluginBundle`/`MarketplaceEntry` имеют
   явный `init(from:)` с `decodeIfPresent` для default-полей, принимается `command`
   или валидный `url`, а `remove` проверяет, что путь остаётся внутри `bundles/`.
   Добавлены проверки «Бандл с HTTP MCP-сервером без command устанавливается» и
   «remove_bundle не удаляет папки вне bundles по ../». Файлы:
   `Services/BundleService.swift`, `App/AppModel+SelfTest.swift`.

3. **Сборка на Xcode 16 / CI (F3).** README и workflow заявляли Xcode 16+/macos-14,
   но `.glassEffect` — API macOS 26 SDK (Xcode 26+/Swift 6.2+); на Xcode 16 сборка
   не скомпилировалась бы. Ветка Liquid Glass обёрнута в `#if compiler(>=6.2)` с
   непрозрачным fallback; CI перенесён на `macos-15`; README уточняет условие
   Liquid Glass. Файлы: `Support/GlassTheme.swift`, `.github/workflows/ci.yml`,
   `README.md`.

4. **Устаревшая документация и матрица совместимости (F4).** В README оставались
   размеры удалённых листов ядра/совместимости, счётчик 556, противоречия про
   отсутствие Plan Mode, `/goal`, PTY-вкладок, follow-up и модели субагентов;
   в `HarnessCompatibility` — заметки про отсутствие PTY/Plan/goal и неверные места
   переключения языка/уведомлений. Всё приведено к фактическому состоянию;
   добавлен раздел про внешние ограничения публикации; исправлен дубль `,,` в
   README. Файлы: `README.md`, `Support/HarnessCompatibility.swift`.

5. **Статические проверки (F5).** В приложении нет `try!`/`fatalError`/force unwrap
   (кроме валидной константы `UUID(...)!`), секретов в репозитории и логе не
   найдено, права файлов данных выставляются `600`, `Info.plist`/entitlements
   валидны, `Localizable.strings` корректен.

## Проверки на финальном состоянии

- Чистый `Scripts/ci.sh` (`DERIVED_DATA=/tmp/melon-harness-v2-clean-build`, сборка с
  нуля): `BUILD SUCCEEDED`, предупреждений Swift нет (только штатное
  `appintentsmetadataprocessor: Metadata extraction skipped`), **560/560**
  (`Проверок: 560 · провалов: 0`), `SELF-TEST PASSED`, **19/19** браузерных
  проверок, `BROWSER SELF-TEST PASSED`, `CI passed`.
- `Scripts/ui-smoke.sh`: `UI smoke passed: app is running`.
- `plutil -lint` (`Info.plist`, entitlements, `Localizable.strings`) — OK;
  `zsh -n` для всех `Scripts/*.sh` — OK; `ast.parse` для mock-серверов — OK.
- Подпись/установка: `/Applications/Melon Harness.app`;
  `codesign --verify --deep --strict` — OK; Identifier `su.melon.harness.v2`;
  Authority Apple Development: ivankuprin22@icloud.com (3H37MHAJF9); TeamIdentifier
  `5M567653AF`; `cmp` с `dist` — совпадение
  (`8bd1c89e20481a705dea0e1b7647994359a0f5fd7cec143fc7cb5e234aa2e15e`);
  процесс запущен (PID 31975); Swift-файлов новее бинарника нет.
- Demo-скриншот (`--demo --demo-agents --screenshot`): 507 563 байт, сохранён.
- Внешние факты: `lipo -info` — `arm64` (thin); `codesign -dv` — `flags=0x0(none)`
  (hardened runtime выключен); App Sandbox выключен; `spctl -a -vv
  /Applications/Melon Harness.app` — `rejected`, origin Apple Development.

## Неопределённости

- Живой melon.su (OTP-письмо, чек-ин, реальные модели/ошибки) не проверялся —
  только mock; для живой проверки нужен код из почты и аккаунт.
- Публичный релиз требует Developer ID, hardened runtime (`--options runtime` с
  проверкой `run_code`/WebKit), notarization, universal-сборки (или явного
  требования Apple Silicon) и проверки на macOS 14–15.
- Удалённый GitHub Actions, Instruments-soak, DMG-установщик и лицензия не проверялись.

## Изменённые файлы

`App/AppModel.swift`, `App/AppModel+SelfTest.swift`, `Services/BundleService.swift`,
`Support/GlassTheme.swift`, `Support/HarnessCompatibility.swift`,
`Views/SettingsGlassView.swift`, `.github/workflows/ci.yml`, `README.md`,
`Design/selftest-headless.log`, `Design/AUDIT-2026-12-24-release-readiness-3.md`,
`specs/release-readiness-audit-3.md`.
