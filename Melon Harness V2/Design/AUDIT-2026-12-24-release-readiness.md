# Аудит Melon Harness V2 — готовность к релизу

Дата: 2026-12-24. Режим: `specloop` (SPEC → BUILD → REVIEW → REPAIR), запись —
`specs/release-readiness-audit.md`. Код и документация проверялись на текущем состоянии
рабочей папки `Melon Harness V2`; V1 и `/Volumes/Z Slim/New API` не изменялись.

## Вердикт

**Готово к выпуску на этой машине.** Все подтверждённые дефекты стабильности и найденные
узкие места производительности исправлены; обязательные проверки зелёные на финальном
состоянии: `BUILD SUCCEEDED` без предупреждений Swift, self-test **512/512**,
browser self-test **19/19**, `ui-smoke` пройден, приложение установлено в
`/Applications/Melon Harness.app`, подпись Apple Development валидна, бинарник совпадает с
`dist`. Demo-интерфейс снят и визуально проверен (чат, сайдбар агентов, размышления,
композер, правая панель).

Ограничения выпуска (не дефекты кода): живой вход melon.su/чек-ин и живой Melon API
проверялись только против mock (нужен код из почты и аккаунт); для распространения на чужие
Mac понадобится Developer ID + notarization (сейчас Apple Development, hardened runtime
выключен, App Sandbox выключен — это нужно для shell/файловых инструментов); длительный
soak-прогон под Instruments не выполнялся; GitHub Actions на удалённом runner не запускался.

## Что проверено

- Все Swift-исходники (36 тыс. строк, 60+ файлов) просмотрены по подсистемам: модели и
  `Codable`, хранилище и бэкапы, агентский цикл и субагенты, инструменты и доступ,
  `ToolExecutor`, MCP/LSP/IM/Telegram/расписания/team tasks/worktree/бандлы, браузер и
  StageKit-автоматизация, PTY/фоновые задачи/`RunSession`/`run_code`, аккаунт Melon и
  Keychain, обновление ядра, редактор, markdown, композер, чат, сайдбары и панели.
- Поиск по проекту: force unwrap/`try!`/`fatalError`, `waitUntilExit`, синхронный ввод-вывод
  в UI, таймеры/циклы, `Task`/`NotificationCenter`, кэши, регэкспы в горячих путях.
- Сборка, оба self-test, UI smoke, установка, `codesign --verify --deep --strict`, `cmp`
  бинарника, `plutil -lint Info.plist`, `zsh -n` для скриптов, demo-скриншот.

## Исправленные дефекты

### Стабильность и сохранность данных

1. **Восстановление из бэкапа могло затереть данные.** `restoreBackup` удалял текущие файлы
   до проверки архива; повреждённый `harness.json` приводил к пустому хранилищу. Теперь
   `harness.json` из архива сначала декодируется, и только потом заменяются файлы
   (`AppModel+Maintenance.swift`). Тест: повреждённый архив не меняет projects/threads.
2. **Жёсткое декодирование `StoredState`/`PersistedData`.** Синтезированный `Codable`
   падал при отсутствии любого необязательного по смыслу ключа. Добавлены `init(from:)` с
   `decodeIfPresent` и значениями по умолчанию (`Models/Models.swift`). Тест: `{}`
   декодируется.
3. **Гонка `RunSession` при быстром перезапуске.** Старый `terminationHandler` мог вызвать
   `finish` уже для нового процесса и сбросить его состояние/вывод. Теперь завершение
   проверяет идентичность процесса (`RunSession.swift`). Тест: `sleep 5` → `sleep 2; echo`
   — новый запуск живёт и завершается штатно.
4. **`clearActiveThread` оставлял старую сводку/сжатие/цель/план.** После очистки чата
   `compactedCount` мог пропускать новые сообщения из запроса, а старая сводка попадала в
   системный промпт. Поля сбрасываются (`AppModel.swift`). Тест.
5. **Очередь при остановке агента.** `finishAgentState` повторно удалял сообщения,
   поставленные в очередь для остановленного чата во время «Останавливаю…»; теперь их
   удаляет только `stopAgent()` в момент остановки, а новые встают в работу
   (`AppModel+Agent.swift`).
6. **Отмена параллельных субагентов.** `handleSubagentBatch` запускал их
   неструктурированными `Task`, которые не отменялись вместе с родителем. Переведено на
   `withTaskGroup` — Stop отменяет и субагентов (`AppModel+HostTools.swift`).
7. **Утечка процессов LSP/MCP при ошибке инициализации.** При сбое `initialize` сессия не
   закрывалась; теперь `close()` вызывается в `catch` (`LSPService.swift`,
   `MCPService.swift`).
8. **OAuth-токен MCP кешировался навсегда.** Теперь учитывается `expires_in` и истёкший
   токен запрашивается заново (`MCPService.swift`).
9. **`git` в worktree без таймаута.** Добавлен watchdog на `timeout` (терминация + SIGKILL),
   а обработчики `worktree_*` вынесены с главного потока в `runOffMain`
   (`WorktreeService.swift`, `AppModel+HostTools.swift`).
10. **Скачивание бандла без лимита размера.** Добавлен предел 80 МБ (`BundleService.swift`).

### Производительность и отзывчивость интерфейса

11. **Редактор кода перекрашивал весь файл на каждый символ.** Теперь подсветка
    откладывается на паузу ввода (0.22 с), регэкспы кешируются, файлы > 400 000 символов
    показываются без синтаксических проходов, позиция курсора сохраняется
    (`CodeEditorView.swift`).
12. **Вывод Run-терминала публиковался на каждый чанк.** Добавлена пакетная выдача ~16 раз/с
    с генерацией запуска (старые чанки не попадают в новый запуск), поиск локального URL
    ограничен хвостом 32 000 символов (`RunSession.swift`).
13. **`estimatedContextTokens` перечитывал проект и навыки на каждый рендер.** Длина
    системного промпта кешируется по ключу состояния (`AppModel+Agent.swift`).
14. **Навыки читались целиком при каждом сборе промпта.** Сканирование читает только
    префикс 32 КБ для frontmatter, полный `SKILL.md` читается по требованию в `skill`
    (`SkillRegistry.swift`, `ToolExecutor.swift`). Тест: тело после 40 КБ загружается.
15. **Навигатор запросов пересчитывался на каждый потоковый токен.** Добавлен кэш отметок
    для открытого чата (`AppModel+ChatUX.swift`, `GlassChatView.swift`); кэш markdown-блоков
    получил лимит памяти 20 МБ.
16. **`Formatting.cleanOneLine` и `Formatting.time`.** Убран регэксп из `cleanOneLine`
    (ручное сворачивание пробелов), `DateFormatter` закешированы под замком
    (`Support/V2Utilities.swift`).
17. **Markdown-парсер компилировал регэксп на каждой строке** для нумерованных списков.
    Заменено ручным разбором маркера (`Views/GlassMarkdown.swift`). Тест.
18. **Превью документов читало файлы и декодировало картинки на главном потоке.**
    Перенесено в `Task.detached`, задача перезапускается по `filesRevision`
    (`Views/DocumentPreviewViews.swift`); `DocumentTextPreview` больше не делит текст дважды.
19. **Файловый редактор перечитывал выбранный файл после каждого `filesRevision`.** Теперь
    сравнивается штамп `размер|mtime` (`Views/GlassFilesView.swift`).
20. **`ProjectDetails` сканировал навыки в `body`.** Количество считается в `.task` с
    кэшированием (`Views/RightBarViews.swift`).
21. **Гонка обновлений `ChangesModel`.** Номера поколений не дают старому снимку git
    перезаписать новый (`Services/ChangesModel.swift`).
22. **Установка навыка из ZIP блокировала UI.** Распаковка вынесена с главного потока
    (`Views/GlassPluginsAndSettings.swift`).

### Сборка, конфигурация, мелочи

23. **`Scripts/run.sh` запускал несуществующий `dist/Melon Harness V2.app`.** Исправлено на
    `dist/Melon Harness.app`.
24. **В `Info.plist` не хватало TCC-описаний** для Рабочего стола, Загрузок, съёмных и
    сетевых томов (проекты могут быть на внешнем диске, браузер скачивает в Downloads).
    Ключи добавлены.
25. **`Scripts/ci.sh` хардкодил путь к `libSwiftUIMacros.dylib`.** Теперь путь берётся из
    `xcode-select -p`, с fallback без плагина.
26. **Дублирование `content.sound = .default`** в уведомлениях и force unwrap `URL(...)!` в
    браузере убраны.
27. **Self-test печатает итог «Проверок: N · провалов: M»** — счётчик больше не зависит от
    подсчёта строк `✓` (в лог иногда попадает системное сообщение sandbox).

## Проверки

- `Scripts/ci.sh` (`DERIVED_DATA=/tmp/melon-harness-v2-build`): `BUILD SUCCEEDED`,
  `SELF-TEST PASSED` — **512 проверок, 0 провалов**, `BROWSER SELF-TEST PASSED` — **19/19**,
  `CI passed`.
- `Scripts/ui-smoke.sh`: `UI smoke passed: app is running`.
- Установка: `/Applications/Melon Harness.app`, `codesign --verify --deep --strict` — OK,
  Authority Apple Development: ivankuprin22@icloud.com (3H37MHAJF9), Identifier
  `su.melon.harness.v2`, `cmp` бинарника с `dist` — совпадение
  (`8e06c909…`), процесс запущен.
- `plutil -lint Info.plist` — OK; `zsh -n Scripts/run.sh Scripts/ci.sh` — OK.
- Demo-скриншот (`--demo --demo-agents --screenshot`): сохранён и визуально проверен.

## Изменённые файлы

`Models/Models.swift`, `App/AppModel.swift`, `App/AppModel+Agent.swift`,
`App/AppModel+ChatUX.swift`, `App/AppModel+HostTools.swift`, `App/AppModel+Maintenance.swift`,
`App/AppModel+AuditChecks.swift`, `App/AppModel+SelfTest.swift`,
`Services/RunSession.swift`, `Services/SkillRegistry.swift`, `Services/ToolExecutor.swift`,
`Services/LSPService.swift`, `Services/MCPService.swift`, `Services/WorktreeService.swift`,
`Services/ChangesModel.swift`, `Services/BundleService.swift`, `Services/BrowserModel.swift`,
`Services/NotificationService.swift`, `Views/CodeEditorView.swift`,
`Views/DocumentPreviewViews.swift`, `Views/GlassChatView.swift`, `Views/GlassFilesView.swift`,
`Views/GlassMarkdown.swift`, `Views/GlassPluginsAndSettings.swift`,
`Views/RightBarViews.swift`, `Support/V2Utilities.swift`, `Support/Info.plist`,
`Scripts/run.sh`, `Scripts/ci.sh`, `README.md`, `Design/selftest-headless.log`.
