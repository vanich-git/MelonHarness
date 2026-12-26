# SpecLoop record — максимально глубокий аудит готовности к релизу

Дата: 2026-12-24
Задача: провести максимально глубокий аудит Melon Harness V2, проверить готовность к
выпуску и релизу, исправить найденные дефекты и подтвердить всё обязательными
проверками (пользователь явно запросил `specloop`).
Базлайн: `specs/release-readiness-audit-2.md`, `specs/settings-simplified.md`
(до аудита — 557 проверок, установленная сборка предыдущего раунда).
Режим: обычный (не strict); независимый ревьюер недоступен — self-review.
Ревизия VCS: `Melon Harness V2` не git-репозиторий.

## SPEC

### Цель
Проверить всё приложение (116 Swift-файлов, ~38,6 тыс. строк, скрипты, конфигурацию,
ресурсы, CI, документацию, подпись и установку), найти и исправить дефекты без новых
функций, пересобрать с нуля, прогнать полный гейт и дать честный вердикт о готовности
к локальному выпуску и о внешних шагах для публичного релиза.

### Область и инварианты
- Вся папка `Melon Harness V2`: Swift-исходники, `Resources`, `Support`, `Scripts`,
  `project.yml`, `.github/workflows/ci.yml`, `README.md`, `Design`, `specs`, `dist`.
- V1 (`/Volumes/Z Slim/Melon Harness/MelonHarness*`, `MelonHarness.xcodeproj`,
  `README.md` корня) и `/Volumes/Z Slim/New API` не изменяются.
- Не добавляются новые функции, настройки и зависимости; исправления минимальные,
  поведение вне найденных дефектов сохраняется.
- Секреты не печатаются и не коммитятся; сборка/установка локальные.

### Требования (стабильные ID)
- **R-01 Глубина аудита.** Проверены все подсистемы: модели/Codable, хранилище и
  резервные копии, агентный цикл, субагенты, инструменты и доступ, MCP/LSP/IM/
  Telegram/расписания/бандлы/worktree, браузер и PTY, аккаунт и Keychain, настройки
  и провайдеры, редактор, markdown, композер, правая панель, топбар, скрипты, CI,
  `Info.plist`, entitlements и подпись; статические сканы по всему дереву (опасные
  конструкции, секреты, сеть/файлы/потоки, TODO/placeholder, устаревшие строки).
- **R-02 Base URL Melon API.** Сохранение настроек «Общие → Подключение» обновляет
  согласованно `baseURL`, `melonBaseURL` и `melonAPIKey`; экран читает и сбрасывает
  Base URL из `melonBaseURL`; аккаунт и переключатель Melon API работают с новым
  адресом; регрессионная проверка в self-test.
- **R-03 Бандлы.** `bundle.json` без `description`/`schema` и с MCP-сервером только
  по `url` (без `command`) принимается; невалидный `url` отклоняется; `remove_bundle`
  не может выйти из `bundles/` по `../`; две регрессионные проверки в self-test.
- **R-04 Сборка Xcode 16+/CI.** Код, использующий SwiftUI API macOS 26
  (`glassEffect`), не ломает сборку на Xcode 16/Swift < 6.2 (compile guard с
  fallback); CI-раннер совместим с требуемым Xcode; чистая сборка проходит.
- **R-05 Документация и матрица совместимости.** README и `HarnessCompatibility`
  не содержат устаревших противоречий (удалённые листы ядра/совместимости, старые
  счётчики проверок, «нет Plan/goal/PTY/follow-up», неверные места переключателей);
  README фиксирует внешние ограничения публичного релиза.
- **R-06 Финальный гейт и установка.** Чистый `Scripts/ci.sh` (новый `DERIVED_DATA`):
  `BUILD SUCCEEDED` без предупреждений Swift, self-test 560/560, browser 19/19;
  `ui-smoke` PASS; `plutil`/`zsh -n`/Python syntax; установка в `/Applications`,
  `codesign --verify --deep --strict`, `cmp` с `dist`, перезапуск; отсутствие
  Swift-файлов новее бинарника; обновлены `Design/selftest-headless.log`, отчёт аудита
  и эта запись.

### Вне рамок (внешние ограничения, фиксируются в отчёте)
- Реальный вход melon.su/чек-ин и реальный Melon API (проверялось против mock).
- Developer ID, hardened runtime, notarization, universal-бинарник и Gatekeeper на
  чужом Mac (сейчас Apple Development, arm64-only, Gatekeeper отклоняет).
- Запуск на macOS 14/15 (собрано и проверено на macOS 27 / Xcode 27).
- Instruments-soak, удалённый GitHub Actions, наличие лицензии/установщика DMG.

### Критерии приёмки
1. R-01…R-05 подтверждены кодом, тестами, выводами команд или файлами.
2. Чистый `Scripts/ci.sh`: build PASS без предупреждений Swift, self-test 560/560
   (0 провалов), browser self-test 19/19.
3. `Scripts/ui-smoke.sh` PASS; установка/подпись/cmp PASS.
4. Нет открытых FAIL/BLOCKED по требованиям; внешние ограничения честно перечислены.
5. README, лог self-test, отчёт и запись обновлены; приложение запущено.

### План проверок
- Обязательные: чистый `Scripts/ci.sh` (`DERIVED_DATA=/tmp/melon-harness-v2-clean-build`),
  `Scripts/ui-smoke.sh`, `codesign --verify --deep --strict`, `cmp` с `dist`.
- Дополнительные: `plutil -lint`, `zsh -n` скриптов, разбор Python mock-серверов,
  `lipo -info`, `codesign -dv` (flags), `spctl --assess`, поиск секретов/опасных
  конструкций/устаревших строк, demo-скриншот, проверка mtime Swift относительно
  бинарника.

### Критерии завершения
SPECLOOP PASS при выполнении всех критериев на финальном состоянии; публичный релиз
без внешних шагов не заявляется как готовый.

## EVIDENCE

### Находки и изменения
| ID | Находка | Исправление | Файлы |
|---|---|---|---|
| F1 | `saveIntegration` менял только `config.baseURL`, не `melonBaseURL`; при смене Base URL Melon API аккаунт и `isMelonProviderActive` оставались на старом адресе | Сохранение пишет `baseURL`, `melonBaseURL`, `melonAPIKey`; экран читает/сбрасывает `melonBaseURL`; регрессионная проверка (560-я группа) | `App/AppModel.swift`, `Views/SettingsGlassView.swift`, `App/AppModel+SelfTest.swift` |
| F2 | `BundleService.decodeBundle` требовал `command` даже для HTTP MCP-сервера и падал на `bundle.json` без `description`/`schema` (синтезированный `Codable` требовал default-поля); `remove_bundle` мог удалить папку вне `bundles/` по `../` | `PluginBundle`/`MarketplaceEntry` декодируют `schema`/`description` через `decodeIfPresent`; принимается `command` или валидный `url`; `remove` проверяет, что путь остаётся в `bundles/`; 2 регрессионные проверки | `Services/BundleService.swift`, `App/AppModel+SelfTest.swift` |
| F3 | README/CI заявляли Xcode 16+/macos-14, но `.glassEffect` требует SDK macOS 26 (Xcode 26+/Swift 6.2+); сборка на Xcode 16 не скомпилировалась бы; CI был на macos-14 | `#if compiler(>=6.2)` вокруг `glassEffect` с fallback; CI-раннер `macos-15`; README уточняет условие Liquid Glass | `Support/GlassTheme.swift`, `.github/workflows/ci.yml`, `README.md` |
| F4 | Устаревшие противоречия в README и заметках `HarnessCompatibility` (удалённые листы, счётчик 556, «нет Plan/goal/PTY/follow-up», неверные места переключателей языка/уведомлений) | README и заметки приведены к фактическому состоянию; добавлены внешние ограничения публикации; исправлен дубль `,,` | `README.md`, `Support/HarnessCompatibility.swift` |
| F5 | Нет открытых дефектов по результатам статических сканов | Подтверждено: в приложении нет `try!`/`fatalError`/force unwrap кроме валидной константы `UUID(...)!`; секретов в репозитории/логе нет; права файлов данных `600`; `Info.plist`/entitlements валидны | — |

### Результаты проверок (финальное состояние)
- Чистый `Scripts/ci.sh` (`DERIVED_DATA=/tmp/melon-harness-v2-clean-build`):
  `BUILD SUCCEEDED`, предупреждений Swift нет (только штатное
  `appintentsmetadataprocessor`), `Проверок: 560 · провалов: 0`,
  `SELF-TEST PASSED`, `BROWSER SELF-TEST PASSED` (`19` ✓), `CI passed`.
- `Scripts/ui-smoke.sh`: `UI smoke passed: app is running`.
- `plutil -lint` (`Info.plist`, entitlements, `Localizable.strings`) — OK;
  `zsh -n` для всех `Scripts/*.sh` — OK; `ast.parse` для обоих mock-серверов — OK.
- Установка: `/Applications/Melon Harness.app`; `codesign --verify --deep --strict`
  — OK; Identifier `su.melon.harness.v2`; Authority Apple Development:
  ivankuprin22@icloud.com (3H37MHAJF9); TeamIdentifier `5M567653AF`;
  `cmp` с `dist` — совпадение (`8bd1c89e20481a705dea0e1b7647994359a0f5fd7cec143fc7cb5e234aa2e15e`);
  процесс запущен (PID 31975); Swift-файлов новее бинарника `dist` нет.
- Demo-скриншот (`--demo --demo-agents --screenshot`): сохранён (507 563 байт).
- Внешние факты: `lipo -info` — `arm64` (thin); `codesign -dv` — `flags=0x0(none)`
  (hardened runtime выключен); `spctl -a -vv /Applications/Melon Harness.app` —
  `rejected`, origin Apple Development (нет notarization); App Sandbox выключен
  (`com.apple.security.app-sandbox = false`).

### Отпечатки изменённых файлов (SHA-256, начало)
- `App/AppModel.swift` — `34cb01d355d3…`
- `App/AppModel+SelfTest.swift` — `99293ba8a9e2…`
- `Services/BundleService.swift` — `1433b30f2652…`
- `Support/GlassTheme.swift` — `9b0e128c9aad…`
- `Support/HarnessCompatibility.swift` — `be5e8c3d5fbf…`
- `Views/SettingsGlassView.swift` — `a23032cdba25…`
- `.github/workflows/ci.yml` — `2a100df2427a…`
- `README.md` — `c9547e60b82e…`
- бинарник `dist` и `/Applications` — `8bd1c89e…aa2e15e`

### Неопределённости и внешние ограничения
- Живой melon.su (письмо/OTP, чек-ин, `/models`, стриминг, реальные ошибки) не
  проверялся — только mock; live-проверка требует кода из почты и аккаунта.
- Публичный релиз не готов без внешних шагов: Developer ID + hardened runtime
  (`--options runtime`, проверить `run_code`/WebKit) + notarization; сейчас
  Apple Development, Gatekeeper `rejected`; сборка только `arm64`; App Sandbox
  выключен осознанно (shell/файловые инструменты).
- macOS 14/15 не запускались (минимальная цель 14.0, проверено на macOS 27/Xcode 27);
  удалённый GitHub Actions не запускался; Instruments-soak не выполнялся; нет LICENSE
  и DMG-установщика.

## REVIEW

Ревьюер: **self-review** (один агент; независимый контекст-ревьюер не предоставлялся,
strict не запрашивался). Проверены фактические файлы, чистая сборка, логи, скрипты,
подпись, установка и demo-скриншот.

| ID | Статус | Подтверждение |
|---|---|---|
| R-01 | PASS | Прочитаны ключевые подсистемы и все изменённые файлы; статические сканы по всему дереву (опасные конструкции, сеть/файлы/потоки, секреты, TODO, устаревшие строки); проверены конфигурация, скрипты, CI, `Info.plist`, entitlements, подпись |
| R-02 | PASS | `saveIntegration` обновляет `baseURL`/`melonBaseURL`/`melonAPIKey`; `SettingsGlassView` читает/сбрасывает `melonBaseURL`; self-test «Base URL Melon API сохраняется в melonBaseURL, baseURL и melonAPIKey» в логе 560/560 |
| R-03 | PASS | `PluginBundle`/`MarketplaceEntry` терпят default-поля; HTTP-бандл без `command` устанавливается; `remove_bundle` с `../` отклоняется и не удаляет внешнюю папку — обе проверки в логе 560/560 |
| R-04 | PASS | `#if compiler(>=6.2)` вокруг `glassEffect`; чистая сборка Xcode 27/Swift 6.4 проходит; CI перенесён на `macos-15`; fallback-ветка Xcode 16 проверена чтением (старый компилятор не исполнялся) |
| R-05 | PASS | README и `HarnessCompatibility` обновлены; поиск не находит старых упоминаний листов ядра/совместимости и счётчика 556; внешние ограничения релиза описаны |
| R-06 | PASS | Чистый CI: build без замечаний, 560/560, 19/19, `CI passed`; `ui-smoke` PASS; `plutil`/`zsh -n`/Python OK; установка, `codesign --verify`, `cmp` PASS; `Design/selftest-headless.log` и отчёт обновлены |

Критерии приёмки 1–5: PASS. Открытых FAIL/BLOCKED по требованиям нет. Публичный
релиз без внешних шагов (Developer ID/notarization/universal/живой сервис) не
заявляется.

## LOOP

- DISCOVER: проверено состояние проекта (не git; 116 Swift-файлов, ~38,6 тыс. строк),
  существующие аудиты/спеки, скрипты, CI, project.yml, Info.plist, entitlements,
  README; статические сканы опасных конструкций/секретов/сетевых и файловых
  операций; прочитаны ключевые подсистемы (роутинг моделей/провайдеров, аккаунт,
  настройки, бандлы/MCP/LSP, ShellRunner/RunCode/ToolExecutor, topbar/окно).
- SPEC: зафиксированы R-01…R-06, внешние ограничения и обязательный гейт в этой
  записи до BUILD.
- BUILD: исправлены F1 (Base URL), F2 (декодирование и безопасность бандлов),
  F3 (compile guard и CI-раннер), F4 (документация/матрица), добавлены 3
  регрессионные проверки; первый прогон CI дал 560 проверок и 1 провал
  («Бандл с HTTP MCP-сервером без command устанавливается»).
- REPAIR (раунд 1): причина провала — синтезированный `Codable` `PluginBundle`
  требовал отсутствующий `description`; добавлены явные `init(from:)` для
  `PluginBundle` и `MarketplaceEntry` с `decodeIfPresent` для default-полей,
  отладочный вывод убран; повторный чистый CI — 560/560, 19/19, `CI passed`;
  `ui-smoke` PASS; установка/подпись/cmp PASS; демо-скриншот сохранён.
- REVIEW: все R-01…R-06 PASS; открытых FAIL/BLOCKED нет.
- Ремонтов в этой записи: **1** (раунд REPAIR после провала регрессионной проверки
  HTTP-бандла); в предыдущей записи `specs/release-readiness-audit-2.md` — 0.
- Итог: **SPECLOOP PASS** — аудит завершён, код готов к локальному выпуску на этом
  Mac; публичный релиз требует внешних шагов (Developer ID, hardened runtime,
  notarization, universal-сборка или явное требование Apple Silicon, живая проверка
  melon.su и запуск на macOS 14–15).
