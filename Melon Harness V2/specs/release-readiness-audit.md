# SpecLoop record — аудит готовности к релизу

Дата: 2026-12-24
Задача: «Проведи ультра глубокий аудит приложения полностью используя скилл specloop и
проверь все прям! … нужна стабильность работы, оптимизация работы и интерфейса, а так же
скорость работы! Ну и твой вердикт выпуска! … без тюнинга и новых доработок.»
Режим: обычный (не strict; независимый ревьюер недоступен — self-review).
Ревизия VCS: `Melon Harness V2` не git-репозиторий; базовая ревизия — состояние до аудита
(512 проверок включает 8 новых проверок аудита).

## SPEC

### Цель
Проверить всё приложение перед релизом на следующей неделе, устранить подтверждённые
дефекты стабильности и узкие места производительности/интерфейса в существующей
функциональности, не добавляя новых возможностей, и дать вердикт готовности к выпуску.

### Область и инварианты
- Проверяются все подсистемы `MelonHarnessV2`: персистентность, агент/субагенты,
  инструменты/доступ, MCP/LSP/IM/Telegram/расписания/worktree/бандлы, браузер, PTY,
  RunSession/JobManager/run_code, аккаунт/Keychain, обновление ядра, редактор, markdown,
  композер, чат, сайдбары/панели, скрипты сборки/CI/установки и `Info.plist`.
- V1 и `/Volumes/Z Slim/New API` не изменяются.
- Никаких новых функций/настроек; только исправления существующего поведения,
  устойчивости, скорости и документации.

### Требования (стабильные ID)
- **R-01 Сохранность данных.** `StoredState`/`PersistedData` декодируются при отсутствии
  ключей; восстановление из бэкапа проверяет `harness.json` до замены файлов и не затирает
  текущие данные повреждённым архивом.
- **R-02 Корректность жизненного цикла.**
  - `clearActiveThread` сбрасывает `summary`, `compactedCount`, `goal`, `goalDone`,
    `planApproved`.
  - `RunSession`: завершение старого процесса не завершает новый запуск; вывод
    пакетируется без гонки поколений; поиск URL ограничен окном.
  - `finishAgentState` не теряет сообщения, поставленные в очередь во время остановки.
  - Отмена родителя отменяет параллельных субагентов (структурная группа задач).
- **R-03 Производительность и отзывчивость.**
  - Редактор: отложенная подсветка, кэш регэкспов, лимит размера файла, сохранение курсора.
  - Терминал Run: пакетная публикация вывода; ограниченный поиск URL.
  - Системный промпт/контекст: кэш длины промпта; префиксное сканирование навыков и полная
    загрузка по требованию; кэш отметок запросов; лимит кэша markdown.
  - Превью документов и установка навыков — вне главного потока; файловый редактор не
    перечитывает неизменённый файл; настройки проекта не сканируют навыки в `body`;
    `ChangesModel` защищён от устаревших обновлений.
  - `Formatting`: кэш форматтеров дат, `cleanOneLine` без регэкспа; markdown-списки без
    регэкспа на строку.
- **R-04 Процессы и сеть.** LSP/MCP закрывают сессию при ошибке `initialize`; OAuth-токен
  MCP учитывает `expires_in`; `git` worktree имеет таймаут и выполняется вне главного
  потока; скачивание бандла ограничено 80 МБ.
- **R-05 Сборка и упаковка.** `Scripts/run.sh` указывает на `dist/Melon Harness.app`;
  `Info.plist` содержит TCC-описания для Desktop/Downloads/Removable/Network volumes;
  `ci.sh` находит `libSwiftUIMacros.dylib` через `xcode-select`; убраны дубль звука
  уведомления и force unwrap в браузере.
- **R-06 Проверки и документация.** Self-test печатает итоговый счётчик; добавлены
  регрессионные проверки для R-01/R-02/R-03; README и `Design/selftest-headless.log`
  обновлены; создан отчёт `Design/AUDIT-2026-12-24-release-readiness.md`.

### Вне рамок
- Новые функции, новые инструменты, смена UX-концепции.
- Живой вход melon.su/чек-ин и живой Melon API (нужны реальные почта/аккаунт; проверка mock).
- Notarization/Developer ID/hardened runtime (подпись Apple Development, App Sandbox off —
  осознанно для shell/файловых инструментов).
- Полный soak-прогон в Instruments и запуск GitHub Actions на удалённом runner.

### Допущения
- Существующие 504 проверки — базовая линия; новые проверки не ослабляют старые.
- Проверки идут против локального mock Melon API, как и в предыдущих итерациях.
- Кэши контекста/запросов — вспомогательные; при изменении состояния ключи инвалидации
  сбрасывают их.

### Критерии приёмки
1. R-01…R-06 реализованы и подтверждены кодом/тестами.
2. `Scripts/ci.sh`: сборка без предупреждений Swift, self-test ≥ 512 проверок (0 провалов),
   browser self-test 19/19.
3. `Scripts/ui-smoke.sh` проходит; demo-скриншот отрисовывается.
4. Установка в `/Applications/Melon Harness.app`: подпись валидна, бинарник совпадает с
   `dist`.
5. Отчёт аудита и README обновлены; дан вердикт выпуска.

### План проверок
- Обязательные: `Scripts/ci.sh` (build → headless self-test → browser self-test),
  `Scripts/ui-smoke.sh`, `codesign --verify --deep --strict`, `cmp` с `dist`.
- Дополнительные: `plutil -lint`, `zsh -n` скриптов, demo-screenshot, поиск опасных
  конструкций по всем исходникам, ручное чтение изменённых фрагментов.

### Критерии завершения
SPECLOOP PASS при выполнении всех критериев приёмки на финальном состоянии; иначе
BLOCKED с точным следующим действием.

## EVIDENCE

### Изменения по требованиям
| ID | Изменения | Файлы |
|---|---|---|
| R-01 | `decodeIfPresent` для StoredState/PersistedData; валидация `harness.json` из архива до замены файлов | `Models/Models.swift`, `App/AppModel+Maintenance.swift` |
| R-02 | Сброс полей в `clearActiveThread`; identity-check в RunSession; удаление повторной чистки очереди в `finishAgentState`; `withTaskGroup` для волн субагентов; пакетный вывод и поколения RunSession | `App/AppModel.swift`, `App/AppModel+Agent.swift`, `App/AppModel+HostTools.swift`, `Services/RunSession.swift` |
| R-03 | Debounce/кэш/лимит подсветки; кэш длины промпта; префиксное сканирование навыков + полная загрузка; кэш запросов и лимит markdown; асинхронное превью/установка навыка; stamp файла; кэш навыков в настройках проекта; generation в ChangesModel; кэш форматтеров и ручной cleanOneLine; ручной разбор нумерованных списков; worktree вне main | `Views/CodeEditorView.swift`, `Services/RunSession.swift`, `App/AppModel+Agent.swift`, `Services/SkillRegistry.swift`, `Services/ToolExecutor.swift`, `App/AppModel+ChatUX.swift`, `Views/GlassChatView.swift`, `Views/DocumentPreviewViews.swift`, `Views/GlassPluginsAndSettings.swift`, `Views/GlassFilesView.swift`, `Views/RightBarViews.swift`, `Services/ChangesModel.swift`, `Support/V2Utilities.swift`, `Views/GlassMarkdown.swift`, `Services/WorktreeService.swift`, `App/AppModel+HostTools.swift` |
| R-04 | Закрытие LSP/MCP при сбое initialize; TTL OAuth-токена; watchdog git; лимит размера бандла | `Services/LSPService.swift`, `Services/MCPService.swift`, `Services/WorktreeService.swift`, `Services/BundleService.swift` |
| R-05 | Путь `run.sh`; TCC-ключи Info.plist; путь macro-плагина в ci.sh; убраны дубль sound и force unwrap | `Scripts/run.sh`, `Support/Info.plist`, `Scripts/ci.sh`, `Services/NotificationService.swift`, `Services/BrowserModel.swift` |
| R-06 | Итоговый счётчик self-test; 8 новых проверок (RunSession ×2, clearActiveThread, повреждённый архив, минимальное декодирование, кэш запросов, cleanOneLine, нумерованный markdown); README/лог/отчёт | `App/AppModel+SelfTest.swift`, `App/AppModel+AuditChecks.swift`, `README.md`, `Design/selftest-headless.log`, `Design/AUDIT-2026-12-24-release-readiness.md` |

### Результаты проверок (финальное состояние)
- `Scripts/ci.sh` (`DERIVED_DATA=/tmp/melon-harness-v2-build`): **BUILD SUCCEEDED**
  (единственное сообщение сборки — ожидаемое `appintentsmetadataprocessor: Metadata
  extraction skipped`), **SELF-TEST PASSED**, **BROWSER SELF-TEST PASSED**, **CI passed**.
- Self-test: в логе `Проверок: 512 · провалов: 0` (`Design/selftest-headless.log`).
  Browser self-test: 19/19.
- `Scripts/ui-smoke.sh`: `UI smoke passed: app is running`.
- Demo-скриншот (`--demo --demo-agents --screenshot`): `снимок сохранён`, файл 506 КБ,
  2480×1640; визуально проверены сайдбар, чат, размышления, субагент, композер, панели.
- Установка: `/Applications/Melon Harness.app`; `codesign --verify --deep --strict` — OK,
  Authority Apple Development: ivankuprin22@icloud.com (3H37MHAJF9), Identifier
  `su.melon.harness.v2`; `cmp` бинарника с `dist` — совпадение
  (`8e06c909c11a6fe7ba5ca5bb9a3841c6a51dc07ae69bb859fe74e09bbc877b7f`); процесс запущен.
- `plutil -lint Info.plist` — OK; `zsh -n Scripts/run.sh Scripts/ci.sh` — OK.
- Поиск: `fatalError`, `try!`, `as!`, `URL(...)!` — не осталось (кроме безопасного
  `unsafeBitCast` в `RunCode` для блоков JavaScriptCore).

### Отпечатки ключевых файлов (SHA-256, финальное состояние)
- `Models/Models.swift` — `d022f1fb…5143d93b`
- `Services/ToolExecutor.swift` — `6f323e51…f10153df`
- `App/AppModel+Agent.swift` — `4a267d84…4a0039a`
- `App/AppModel+HostTools.swift` — `59b80160…c5a824e`
- `App/AppModel.swift` — `e2c130a0…c2088bca`
- `App/AppModel+ChatUX.swift` — `833d8e11…8b708b`
- `App/AppModel+Maintenance.swift` — `978ac5a9…085d9cb7`
- `App/AppModel+SelfTest.swift` — `555ee8e1…de19f9f`
- `Services/RunSession.swift` — `05fb345f…710c1339`
- `Services/SkillRegistry.swift` — `2012c670…90be057a`
- `Services/MCPService.swift` — `ac8812f0…bcaead04`
- `Services/LSPService.swift` — `432103b1…6094988`
- `Views/CodeEditorView.swift` — `e4a7a45f…429b69fe`
- `Views/DocumentPreviewViews.swift` — `5cce1f21…4b8ee`
- `Support/Info.plist` — `5a08e88b…222e76e`
- `Scripts/run.sh` — `df2b9fef…e46180`
- `Scripts/ci.sh` — `66f4c3f1…7ca773`
- `README.md` — `8e638833…a0c8e7b`
- `Design/selftest-headless.log` — `d16e482c…9214f`
- бинарник `dist` и `/Applications` — `8e06c909…77b7f`

### Неопределённости
- Живой аккаунт/API не проверялись (mock). Риск внешних изменений API остаётся.
- Notarization/Developer ID не проверялись; текущая подпись Apple Development подходит для
  этой машины/внутреннего распространения, для чужих Mac нужна нотация Apple.
- Реальное потребление памяти/CPU под Instruments и длительный soak не измерялись;
  оптимизации подтверждены кодом, self-test, UI smoke и demo-скриншотом.

## REVIEW

Ревьюер: **self-review** (один агент; независимый контекст-ревьюер не предоставлялся;
strict-режим не запрашивался). Проверялись фактические файлы на диске, вывод CI,
логи self-test/browser, результаты установки, `codesign`/`cmp`, demo-скриншот.

| ID | Статус | Подтверждение |
|---|---|---|
| R-01 | PASS | Тесты «R18: повреждённый архив не затирает текущие данные», «Хранилище: отсутствующие поля получают значения по умолчанию»; self-test 512/512 |
| R-02 | PASS | Тесты «clearActiveThread сбрасывает сводку, сжатие, цель и утверждение плана», «RunSession: завершение старого процесса не закрывает новый запуск», «RunSession: новый запуск завершается штатно после быстрого перезапуска»; парные субагенты в self-test; код `finishAgentState`/`withTaskGroup` проверен |
| R-03 | PASS | Изменения собраны без предупреждений; тесты «skill загружает SKILL.md по имени целиком…», «Навигатор запросов: кэш обновляется при новом запросе», «Formatting.cleanOneLine…», «Markdown: нумерованные списки…»; UI smoke и demo-скриншот |
| R-04 | PASS | Код `close()` в catch LSP/MCP, TTL кэша OAuth, watchdog WorktreeService, лимит размера бандла; существующие MCP/LSP/worktree self-test прошли |
| R-05 | PASS | `plutil -lint` OK, `zsh -n` OK, `test -d dist/Melon Harness.app` OK; сборка/подпись/установка прошли |
| R-06 | PASS | `Проверок: 512 · провалов: 0`, `SELF-TEST PASSED`, `BROWSER SELF-TEST PASSED` (19), `CI passed`, `UI smoke passed`, README и отчёт обновлены |

Критерии приёмки: все PASS. Открытых FAIL/BLOCKED нет. Остаточные ограничения перечислены
в отчёте и не являются дефектами кода (живые данные, нотаризация, soak, удалённый CI).

## LOOP

- DISCOVER: изучены структура проекта (36 тыс. строк Swift), README, скрипты, `project.yml`,
  `Info.plist`, entitlements, журнал прошлых аудитов/спеков; базовая линия — зелёный CI
  (504 проверки), `ui-smoke`, установленная сборка.
- BUILD: реализованы R-01…R-06; добавлены 8 проверок; первый прогон `ci.sh` — PASS
  (внутренний счёт 512; три предупреждения сборки).
- REPAIR #1: исправлены предупреждения сборки (неиспользуемая переменная в
  `handleStreamEvent`, actor-isolated значение по умолчанию в `expandedChatWindow`,
  неиспользуемый `markerEnd`), добавлена защита поколений пакетного вывода `RunSession`.
- REPAIR #2: финальная оптимизация/укрепление — кэш навыков в настройках проекта, лимит
  размера скачиваемого бандла, убран force unwrap в браузере; итоговый счётчик проверок;
  пересобран и переустановлен финальный бинарник.
- Накопленное число исправлений (repair count): **2**.
- Итоговые проверки на финальном состоянии: build PASS, self-test 512/512, browser 19/19,
  ui-smoke PASS, install/codesign/cmp PASS, demo-screenshot PASS.
- Итог: **SPECLOOP PASS**, вердикт выпуска: готово к релизу на этой машине (см.
  ограничения по живым данным и нотаризации в отчёте).
