# SpecLoop record — исправление дефектов доступа агента

Дата: 2026-12-24
Задача: «Исправь все дефекты» (по отчёту `Design/AUDIT-2026-12-24-agent-access.md`).
Режим: обычный (не strict, независимый ревьюер недоступен — см. REVIEW).
Ревизия VCS: проект не git-репозиторий; базовая ревизия — состояние до правок,
зафиксированы SHA-256 итоговых файлов (см. EVIDENCE).

## SPEC

### Цель
Устранить все семь дефектов аудита доступа агента (P1 3.1–3.3 и P2 3.4–3.7), не меняя
остальное поведение: режимы доступа, Plan Mode, субагенты, хостовые инструменты и
системный промпт должны быть согласованы между собой, а покрытие self-test — полным.

### Требования (стабильные ID)
- **R-01 (3.1)** Системный промпт перечисляет только доступные инструменты: фильтр по
  `accessMode`, Plan Mode потока, ядру, плагинам; текст правил и контекст соответствуют
  выбранному режиму.
- **R-02 (3.2)** Plan Mode привязан к потоку раунда (`thread.planApproved`), а не к
  `activeThread`; `toolSchemas`, промпт, субагентские схемы и `ToolExecutor` используют
  состояние плана своего потока; мутирующие вызовы блокируются на исполнении (включая
  `run_code` и изменяющие действия `plugin_manager`/`team_tasks`).
- **R-03 (3.3)** Режим доступа фиксируется один раз на раунд и передаётся в `systemPrompt`,
  `toolSchemas`, `ToolExecutor` и хостовые обработчики (`present`, `plugin_manager`,
  `team_tasks`); живой `config.accessMode` во время раунда на них не влияет.
- **R-04 (3.4)** Побочные эффекты `readOnly` (снимки браузера в store, запуск MCP/LSP,
  чтение навыков из домашних каталогов, субагент только на чтение) явно задокументированы
  в `AccessMode.detail`, README и матрице совместимости; классификация инструментов
  сохранена осознанно.
- **R-05 (3.5)** Подпись поповера говорит, что режим действует для всех чатов и
  субагентов; выбранная строка имеет accessibility-трейт `.isSelected`.
- **R-06 (3.6)** Промпт субагента сообщает режим доступа, рабочую папку и состояние
  Plan Mode.
- **R-07 (3.7)** Self-test покрывает все мутирующие инструменты и алиасы, фильтрацию
  системного промпта, субагента (промпт, схемы, Plan Mode), переданный режим хостовых
  инструментов, явные режимы `present`, побочные инструменты `readOnly` и тексты режима.

### Вне рамок
- Изменение V1 и `/Volumes/Z Slim/New API`.
- Изменение семантики классификации инструментов (`browser_screenshot`, `mcp_*`/`lsp_*`
  остаются разрешёнными в `readOnly` и описаны честно).
- Перенос режима доступа на уровень чата (решение: режим глобальный, как в `AppConfig`).

### Допущения
- Все чаты имеют рабочую папку (проект или рабочая область по умолчанию), поэтому
  `systemPrompt` использует `hasProject: true`.
- `handleHostTool` сохраняет fallback на `config.accessMode` и `planModePending = false`
  для прямых вызовов из self-test и старых мест.
- `ToolExecutor.planModePending` по умолчанию `false`, чтобы не менять поведение
  существующих исполнителей.

### Критерии приёмки
1. Все R-01…R-07 реализованы в коде и подтверждены проверками.
2. `Scripts/ci.sh`: сборка, self-test (≥ 500 проверок) и browser self-test (19) проходят.
3. `Scripts/ui-smoke.sh` проходит.
4. Приложение установлено в `/Applications/Melon Harness.app`, подпись Apple Development
   валидна, бинарник совпадает с `dist`.
5. README, `Design/selftest-headless.log` и матрица совместимости обновлены.

### План проверок
- Обязательные: `Scripts/ci.sh` (build → self-test против mock → browser self-test),
  `Scripts/ui-smoke.sh`, `codesign --verify --deep --strict`, `cmp` бинарника с `dist`.
- Дополнительные: поиск остаточных `config.accessMode`/`activeThread?.planApproved` в
  местах, где нужен снимок раунда; проверка наличия новых проверок в
  `/tmp/melon-ci-selftest.log`; ручной просмотр изменённых фрагментов кода.

### Критерии завершения
SPECLOOP PASS: все критерии приёмки подтверждены на текущем состоянии, открытых
дефектов/регрессий нет либо они закрыты после repair-цикла.

## EVIDENCE

### Изменения по требованиям
| ID | Изменения | Файлы |
|---|---|---|
| R-01 | Общий предикат `isToolAvailable`; фильтрация `toolLines` в `systemPrompt`; суффикс «Ещё N недоступно…»; обновлён текст правил; `systemPrompt`/`apiMessages` принимают снимок `accessMode` | `App/AppModel+Agent.swift` |
| R-02 | `toolSchemas(hasProject:thread:accessMode:)`; `systemPrompt` использует `thread.planApproved`; `ToolExecutor.planModePending` и проверка в `execute`; `handleHostTool`/`handlePluginManager`/`handleTeamTasks` отклоняют изменяющие действия до утверждения плана; субагент получает план родителя | `App/AppModel+Agent.swift`, `App/AppModel+HostTools.swift`, `Services/ToolExecutor.swift` |
| R-03 | Снимок `accessMode`/`planPending` в `runModelRound` и `runSubagentLoop`; проброс в `ToolExecutor`, host-closure, `handleHostTool`; `handlePresent`, `handleTeamTasks`, `handlePluginManager` используют переданный режим | `App/AppModel+Agent.swift`, `App/AppModel+HostTools.swift` |
| R-04 | Обновлён `AccessMode.readOnly.detail`; README и матрица совместимости описывают MCP/LSP, снимки в store, пользовательские навыки и субагента | `Models/Models.swift`, `README.md`, `Support/HarnessCompatibility.swift` |
| R-05 | `AccessMode.scopeNote` и его использование в поповере; `.accessibilityAddTraits(selected ? .isSelected : [])` | `Models/Models.swift`, `Views/AccessModePopover.swift` |
| R-06 | `subagentSystemPrompt(project:thread:accessMode:)` с режимом, рабочей папкой и Plan Mode; `subagentAPIMessages` принимает снимок режима | `App/AppModel+HostTools.swift` |
| R-07 | Новые проверки в self-test (25 шт.): все мутирующие инструменты и алиасы, промпт, субагент (промпт/схемы/план), снимок режима, хостовые инструменты и `present` с явным режимом, Plan Mode в схемах/промпте/исполнителе/хостах, тексты режима | `App/AppModel+SelfTest.swift` |

### Результаты проверок (текущее состояние)
- `Scripts/ci.sh` (DERIVED_DATA=/tmp/melon-harness-v2-build): **BUILD SUCCEEDED**,
  **SELF-TEST PASSED**, **BROWSER SELF-TEST PASSED**, **CI passed**.
- Self-test: **504 из 504** (лог `/tmp/melon-ci-selftest.log`, копия
  `Design/selftest-headless.log`, 504 строки `✓`). Browser self-test: **19 из 19**
  (`/tmp/melon-ci-browser.log`).
- `Scripts/ui-smoke.sh`: **UI smoke passed: app is running**.
- Установка: `Scripts/install.sh` → `/Applications/Melon Harness.app`;
  `codesign --verify --deep --strict` — успешно; Authority: Apple Development:
  ivankuprin22@icloud.com (3H37MHAJF9); Identifier `su.melon.harness.v2`.
- `cmp dist/.../Melon Harness /Applications/.../Melon Harness` — совпадение (SHA-256
  `da79cae7f0b731f5b567d529353404268a09fff5d7bec80e6eff10ee9a780e60`).
- Приложение запущено (PID 35699).
- Поиск остатков: `activeThread?.planApproved`, `config.accessMode == .readOnly`,
  старые вызовы `handlePresent/handlePluginManager/handleTeamTasks` без параметров — не
  найдены.

### SHA-256 итоговых файлов
- `MelonHarnessV2/Models/Models.swift` — `7e467fee…d34a9a`
- `MelonHarnessV2/Views/AccessModePopover.swift` — `919fc3e0…64c63bb`
- `MelonHarnessV2/Services/ToolExecutor.swift` — `571d6a42…0f01ab2`
- `MelonHarnessV2/App/AppModel+Agent.swift` — `039b3f45…83aa5`
- `MelonHarnessV2/App/AppModel+HostTools.swift` — `2563417e…62cb32e`
- `MelonHarnessV2/App/AppModel+SelfTest.swift` — `8eeaf391…a5059`
- `MelonHarnessV2/Support/HarnessCompatibility.swift` — `098d3e8d…8808837`
- `README.md` — `ffc86058…3a27b4`
- `Design/selftest-headless.log` — `9d9c9716…0ec4f9`

### Неопределённости
- Визуальная проверка поповера и VoiceOver-трейта не выполнялась (только сборка и
  текстовые проверки); `.accessibilityAddTraits` скомпилирован.
- Полный цикл реального агента с живым API не запускался; проверки идут против mock
  Melon API (как и в предыдущих прогонах).

## REVIEW

Ревьюер: self-review (один агент, независимый контекст-ревьюер не предоставлен;
strict-режим не запрашивался). Проверялись фактические файлы на диске, вывод `ci.sh`,
логи self-test/browser и результаты установки.

| ID | Статус | Подтверждение |
|---|---|---|
| R-01 | PASS | `isToolAvailable` общий для `systemPrompt` и `toolSchemas`; self-test: «Системный промпт в «Только чтение» не перечисляет скрытые инструменты», «…перечисляет доступные инструменты чтения», «Plan Mode: до утверждения промпт не перечисляет инструменты записи», «…утверждённый план возвращает инструменты записи в промпт» |
| R-02 | PASS | `toolSchemas(..., thread:, accessMode:)`; `ToolExecutor.planModePending`; проверки: «Plan Mode смотрит на план переданного потока…», «Plan Mode: утверждённый фоновый чат…», «Схемы субагента наследуют состояние Plan Mode своего потока», «ToolExecutor в Plan Mode блокирует…», «run_code в Plan Mode…», «Plan Mode блокирует изменение общих задач…», «…переключение плагинов…» |
| R-03 | PASS | Снимок режима в раунде и субагенте; проверки: «Системный промпт берёт режим из снимка раунда…», «team_tasks соблюдает режим исполнителя…», «plugin_manager соблюдает режим исполнителя…», «present соблюдает режим исполнителя: fullAccess… / workspaceWrite…» |
| R-04 | PASS | Обновлены `AccessMode.detail`, README, матрица; проверки: «Описание «Только чтение» честно говорит про MCP/LSP, снимки и рабочую папку», «В «Только чтение» остаются снимки браузера, MCP/LSP, субагент, навыки и списки плагинов/задач» |
| R-05 | PASS | `AccessMode.scopeNote` в поповере, `.accessibilityAddTraits`; проверка «Подпись режима говорит, что он действует для всех чатов и субагентов» |
| R-06 | PASS | `subagentSystemPrompt(project:thread:accessMode:)`; проверки «Промпт субагента сообщает режим доступа и рабочую папку», «Промпт субагента сообщает, что план ещё не утверждён» |
| R-07 | PASS | 504 проверки, покрытие из SPEC подтверждено логом; «Режим «Только чтение» скрывает все мутирующие инструменты из схем ()», «ToolExecutor в «Только чтение» блокирует все мутирующие инструменты и алиасы ()» |

Критерии приёмки: все PASS (код, CI, UI smoke, установка, документация).
Открытых FAIL/BLOCKED нет.

## LOOP

- Раунд 1 (BUILD): реализованы R-01…R-07, добавлена 21 проверка; `ci.sh` — PASS
  (500 проверок, browser 19).
- Раунд 2 (REPAIR #1): self-review нашёл пробел в R-02 — изменяющие действия
  `plugin_manager`/`team_tasks` не блокировались до утверждения плана; добавлены
  `planModePending` в хостовые обработчики и 2 проверки; `ci.sh` — PASS (502).
- Раунд 3 (REPAIR #2): self-review нашёл пробел в R-07 — не было проверки наследования
  схем субагентом; `subagentToolSchemas` открыт для проверки, добавлены 2 проверки;
  `ci.sh` — PASS (504), `ui-smoke` — PASS, установка и `codesign` — PASS.
- Накопленное число исправлений (repair count): **2**.
- Попытки по находкам: R-02-host-plan → 1 попытка, закрыто; R-07-subagent-coverage →
  1 попытка, закрыто.
- Итог: **SPECLOOP PASS**.
