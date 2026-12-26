# SpecLoop record — повторный аудит готовности к релизу

Дата: 2026-12-24
Задача: убрать тонкие рамки у моделей в окне выбора моделей; провести ультра глубокий аудит
приложения по `specloop`, исправить всё нужное без новых функций и обновить приложение на Mac.
Базлайн: `specs/release-readiness-audit.md` (512 проверок, 2 ремонта, установленная сборка
`8e06c909…`). Режим: обычный (не strict); независимый ревьюер недоступен — self-review.
Ревизия VCS: `Melon Harness V2` не git-репозиторий.

## SPEC

### Цель
Убрать визуальные рамки у строк выбора моделей и повторно проверить всё приложение перед
релизом на следующей неделе; подтвердить стабильность, скорость и корректность, исправить
найденные дефекты, пересобрать, проверить и установить обновление.

### Область и инварианты
- `Views/ModelPickerPopover.swift`: строки моделей без постоянной тонкой рамки.
- Все подсистемы `MelonHarnessV2`: повторный аудит после предыдущего раунда; без новых
  функций, настроек и изменения поведения, кроме исправления дефектов.
- V1 и `/Volumes/Z Slim/New API` не изменяются.

### Требования (стабильные ID)
- **R-01 Окно выбора моделей.** У строк моделей нет тонких рамок (`glassHairline`); hover-фон
  и выбранная модель (галочка) сохранены.
- **R-02 Изоляция состояния правой панели.** Вкладки документа, субагента и фоновой задачи
  имеют собственное состояние по `tab.id`; черновик композера субагента не перетекает в
  другой чат/вкладку.
- **R-03 Автоскролл субагента.** Открытый чат субагента прокручивается только при изменениях
  своего `SubagentRun`, а не при любом `subagentRevision`.
- **R-04 Устойчивость shell-вывода.** `ShellRunner.capture` ограничивает память на огромном
  выводе (head/tail по 1 МБ с маркером), корректно декодирует UTF-8 и имеет регрессионную
  проверку в self-test.
- **R-05 Повторный аудит.** Проверены все подсистемы и опасные паттерны; новых блокирующих
  дефектов не осталось; предыдущие 512 проверок и исправления сохранены.
- **R-06 Проверка, установка, документация.** `ci.sh` (build + 513 self-test + 19 browser),
  `ui-smoke`, установка в `/Applications`, `codesign`, `cmp`, обновлённые README/лог/отчёт.

### Вне рамок
- Новые функции/инструменты/настройки.
- Живой вход melon.su/чек-ин и живой Melon API (mock), notarization/Developer ID, soak в
  Instruments, удалённый GitHub Actions.

### Критерии приёмки
1. R-01…R-06 подтверждены кодом, тестами и/или скриншотом.
2. `Scripts/ci.sh`: build PASS без предупреждений Swift, self-test ≥ 513 проверок (0
   провалов), browser self-test 19/19.
3. `Scripts/ui-smoke.sh` PASS; скриншот выбора моделей без рамок.
4. Приложение установлено в `/Applications/Melon Harness.app`, подпись валидна, бинарник
   совпадает с `dist`.
5. README, `Design/selftest-headless.log`, отчёт обновлены; приложение перезапущено.

### План проверок
- Обязательные: `Scripts/ci.sh`, `Scripts/ui-smoke.sh`, `codesign --verify --deep --strict`,
  `cmp` с `dist`.
- Дополнительные: demo-скриншот окна выбора моделей, проверка отсутствия файлов новее
  бинарника, поиск опасных конструкций, чтение изменённых фрагментов.

### Критерии завершения
SPECLOOP PASS при выполнении всех критериев на финальном состоянии.

## EVIDENCE

### Изменения по требованиям
| ID | Изменения | Файлы |
|---|---|---|
| R-01 | Удалён `glassHairline` из `ModelPickerRow`; hover-фон и галочка сохранены | `Views/ModelPickerPopover.swift` |
| R-02 | `.id(tab.id)` для `.document`, `.subagentChat`, `.job` в правой панели | `Views/RightBarViews.swift` |
| R-03 | `runSignature` для конкретного запуска и `.onChange(of: signature)` вместо общего `subagentRevision` | `Views/AgentsSidebarViews.swift` |
| R-04 | `ShellRunner.readCaptured` (head/tail по 1 МБ, маркер пропуска, устойчивый UTF-8); новый тест на 2,5 МБ вывода | `Services/ShellRunner.swift`, `App/AppModel+SelfTest.swift` |
| R-05 | Повторный аудит всех подсистем; предыдущие исправления сохранены; новых блокеров нет | — |
| R-06 | README/лог/отчёт обновлены; приложение пересобрано и установлено | `README.md`, `Design/selftest-headless.log`, `Design/AUDIT-2026-12-24-release-readiness-2.md` |

### Результаты проверок (финальное состояние)
- `Scripts/ci.sh` (`DERIVED_DATA=/tmp/melon-harness-v2-build`): `BUILD SUCCEEDED`
  (только ожидаемое `appintentsmetadataprocessor` сообщение), `SELF-TEST PASSED`
  (`Проверок: 513 · провалов: 0`), `BROWSER SELF-TEST PASSED` (19/19), `CI passed`.
- `Scripts/ui-smoke.sh`: `UI smoke passed: app is running`.
- Скриншот окна выбора моделей (`--demo --open-model-picker --open-model-picker-page free
  --screenshot`): файл 720×960 сохранён; визуально строки без тонких рамок.
- Установка: `/Applications/Melon Harness.app`; `codesign --verify --deep --strict` — OK,
  Authority Apple Development: ivankuprin22@icloud.com (3H37MHAJF9), Identifier
  `su.melon.harness.v2`; `cmp` с `dist` — совпадение
  (`0169da9db307794301378fcacc574e27f52371268a0293ffebc254f659f4ede2`); процесс запущен
  (PID 49041).
- Swift-файлов новее бинарника `dist` нет.

### Отпечатки изменённых файлов (SHA-256)
- `Views/ModelPickerPopover.swift` — `e5426696…b6ba38`
- `Views/RightBarViews.swift` — `632b2627…46c251`
- `Views/AgentsSidebarViews.swift` — `e01cc426…c0998`
- `Services/ShellRunner.swift` — `dcdff73f…28f306`
- `App/AppModel+SelfTest.swift` — `d37c62d1…71ed55`
- `README.md` — `b1dbe0ad…d8f11e`
- `Design/selftest-headless.log` — `4f22bc74…78eab`
- бинарник `dist` и `/Applications` — `0169da9d…f4ede2`

### Неопределённости
- Живой аккаунт/API не проверялись (mock); notarization/Developer ID не проверялись;
  Instruments-soak и удалённый CI не запускались. Это ограничения среды, не дефекты кода.

## REVIEW

Ревьюер: **self-review** (один агент; независимый контекст-ревьюер не предоставлялся;
strict не запрашивался). Проверены фактические файлы, вывод CI, логи, скриншот, установка и
подпись.

| ID | Статус | Подтверждение |
|---|---|---|
| R-01 | PASS | `ModelPickerRow` без `glassHairline`; скриншот «Бесплатные модели» 720×960 без рамок, галочка выбранной модели и hover-фон на месте |
| R-02 | PASS | `.id(tab.id)` для document/subagentChat/job в `RightBarViews`; сборка и UI smoke прошли |
| R-03 | PASS | `runSignature`/`.onChange(of: signature)` в `SubagentChatGlassView`; сборка прошла, self-test субагентов зелёный |
| R-04 | PASS | `readCaptured` в `ShellRunner`; тест «ShellRunner ограничивает память на гигантском выводе команды» в логе (513/513) |
| R-05 | PASS | Повторный аудит выполнен; `Проверок: 513 · провалов: 0`, регрессий нет |
| R-06 | PASS | `CI passed`, 19/19 browser, UI smoke PASS, установка/подпись/cmp PASS, README/лог/отчёт обновлены |

Критерии приёмки: все PASS. Открытых FAIL/BLOCKED нет.

## LOOP

- DISCOVER: проверено состояние после прошлого аудита (Swift-файлы не новее бинарника);
  просмотрены `ModelPickerPopover`, `RightBarViews`, `AgentsSidebarViews`, `ShellRunner`,
  редактор, терминалы, плагины, настройки, документы, markdown, модели, агент, субагенты,
  хранилище и скрипты; проверены опасные паттерны и синхронный ввод-вывод.
- BUILD: реализованы R-01…R-06, добавлена проверка R-04; первый прогон `ci.sh` — PASS
  (513/513, Swift-предупреждений нет), `ui-smoke` — PASS, скриншот выбора моделей снят и
  проверен, приложение установлено и перезапущено.
- REVIEW: все требования PASS; ремонтов в этом раунде не потребовалось.
- Накопленное число исправлений (repair count) в этой записи: **0** (в предыдущей записи
  `specs/release-readiness-audit.md` — 2).
- Итог: **SPECLOOP PASS**, вердикт: готово к выпуску на этой машине; приложение обновлено.
