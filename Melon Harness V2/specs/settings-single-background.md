# SpecLoop record — один общий фон окна «Настройки»

Дата: 2026-12-24
Задача: в модальном окне «Настройки» всё ещё видны два фона — фон модального
окна и фон у элементов; сделать все элементы прозрачными на одном общем фоне
модального окна.
Скилл: `specloop`.
Базлайн: `specs/provider-model-loading-fix.md` (556 проверок, 1 ремонт,
установленная сборка `d374314b…`). Режим: обычный (не strict); независимый
ревьюер недоступен — self-review. Ревизия VCS: не git-репозиторий.

## SPEC

### Цель
Внутри модального окна «Настройки» единственный фон — сама панель окна. Все
панели, карточки, строки, поля, бейджи, обычные кнопки, иконки-круги и
переключатели уровня рассуждений не имеют собственной заливки/материала:
только прозрачный фон и тонкая hairline-рамка. Сохранены только первичные
accent-кнопки, треки тумблеров и временный тост.

### Область и инварианты
- `Support/GlassTheme.swift`: варианты `GlassPillKind.plain/plainDanger`,
  `NavigationButtonSurface.plain` без постоянной заливки.
- `Views/SettingsStyle.swift`: `settingsPanel/settingsRow/settingsField`,
  `SettingsIconBadge`, `SettingsBadge`, `SettingsEffortPicker` без заливок.
- `Views/SettingsGlassView.swift`, `SettingsProvidersTab.swift`,
  `SettingsMCPTab.swift`, `GlassPluginsAndSettings.swift`: перевод элементов
  на прозрачные варианты, удаление оставшихся фоновых заливок.
- Функциональное поведение (провайдеры, модели, аккаунт, плагины, MCP) не
  меняется.

### Требования (стабильные ID)
- **R-01 Один фон.** Внутри модального окна «Настройки» нет элементов с
  собственной фоновой заливкой/`ultraThinMaterial`: панели, строки, поля,
  бейджи, обычные и опасные кнопки, иконки-круги, выбор языка/вкладки,
  переключатель усилий — прозрачные с hairline-рамкой; accent-кнопки,
  тумблеры и тост сохраняют функциональный вид.
- **R-02 Функциональность.** Все прежние действия работают: вкладки, чек-ин,
  выбор субагента, провайдеры (загрузка/ошибки/ручное добавление моделей),
  MCP, плагины; self-test и UI smoke проходят.
- **R-03 Проверки, установка, документация.** Сборка без предупреждений Swift,
  `ci.sh` (self-test ≥ 556, browser 19/19), `ui-smoke`, скриншоты всех
  вкладок и редактора провайдера, установка/подпись/cmp, README/лог/отчёт.

### Критерии приёмки
1. Скриншоты всех вкладок и редактора провайдера подтверждают единый фон без
   заливок у элементов.
2. `Scripts/ci.sh` PASS (0 провалов), `Scripts/ui-smoke.sh` PASS.
3. Приложение установлено в `/Applications/Melon Harness.app`, подпись и `cmp`
   с `dist`, процесс запущен.
4. Документация обновлена.

### План проверок
- Обязательные: `Scripts/ci.sh`, `Scripts/ui-smoke.sh`, `codesign --verify
  --deep --strict`, `cmp` с `dist`, скриншоты.
- Дополнительные: поиск оставшихся `.fill/.background/ultraThinMaterial` в
  файлах настроек; проверка, что вне настроек поведение не затронуто.

### Критерии завершения
SPECLOOP PASS при выполнении всех критериев на финальном состоянии.

## EVIDENCE

### Изменения по требованиям
| ID | Изменения | Файлы |
|---|---|---|
| R-01 | Прозрачные `.plain`/`.plainDanger` кнопки и `.plain` иконки-кнопки; `settingsPanel/settingsRow/settingsField` без заливки; прозрачные `SettingsIconBadge`, `SettingsBadge`, `SettingsEffortPicker`; удалены фоновые заливки полей, языка, вкладок, чипов и hover-карточек | `Support/GlassTheme.swift`, `Views/SettingsStyle.swift`, `Views/SettingsGlassView.swift`, `Views/SettingsProvidersTab.swift`, `Views/SettingsMCPTab.swift`, `Views/GlassPluginsAndSettings.swift` |
| R-02 | Функциональность не менялась; self-test 556/556, browser 19/19, UI smoke | `App/*`, `Views/*` |
| R-03 | Скриншоты всех вкладок/редактора/ошибки, установка, подпись, cmp, README/лог/отчёт | `README.md`, `Design/selftest-headless.log`, `Design/SETTINGS-SINGLE-BACKGROUND-2026-12-24.md`, `Design/screenshots/*` |

### Результаты проверок (финальное состояние)
- `Scripts/ci.sh`: `BUILD SUCCEEDED` без предупреждений Swift,
  `Проверок: 556 · провалов: 0`, `SELF-TEST PASSED`, `BROWSER SELF-TEST PASSED`
  (19/19), `CI passed`.
- `Scripts/ui-smoke.sh`: `UI smoke passed: app is running`.
- Скриншоты: `Design/screenshots/settings-account.png`,
  `settings-general.png`, `settings-providers.png`,
  `settings-providers-editor.png`, `settings-plugins.png`, `settings-mcp.png`,
  `settings-provider-load-error.png` — один фон окна без внутренней
  подложки-панели и без заливок элементов.
- Установка: `/Applications/Melon Harness.app`; `codesign --verify --deep
  --strict` — OK; `cmp` с `dist` — совпадение
  (`f99d0e14c42919f2c9070eb789464369553a5553e57c8bddeb8b8bebade3d449`);
  процесс запущен (PID 3420); Swift-файлов новее бинарника нет.

### Отпечатки изменённых файлов (SHA-256, начало)
- `Support/GlassTheme.swift` — `82984fd00989…`
- `Views/SettingsStyle.swift` — `619d5118bfc6…`
- `Views/SettingsGlassView.swift` — `88e5469410f8…`
- `Views/GlassRootView.swift` — `fe75e2ef38eb…`
- `Views/SettingsProvidersTab.swift` — `c325ffde2427…`
- `Views/SettingsMCPTab.swift` — `5563200d8da0…`
- `Views/GlassPluginsAndSettings.swift` — `b4f43d1a82b3…`

## REVIEW

Ревьюер: **self-review** (независимый ревьюер недоступен). Проверены grep по
заливкам, скриншоты всех вкладок и редактора, CI, UI smoke, установка/подпись.

| ID | Статус | Подтверждение |
|---|---|---|
| R-01 | PASS | В файлах настроек не осталось фоновых заливок/`ultraThinMaterial` у элементов; убран вложенный `.glassPanel` с отступом 10 pt — фон заполняет всё окно и обрезается по скруглению; скриншоты подтверждают один фон |
| R-02 | PASS | `Проверок: 556 · провалов: 0`, browser 19/19, `CI passed`, UI smoke PASS |
| R-03 | PASS | Скриншоты обновлены, приложение установлено/подписано/совпадает с `dist`, запущено; README/лог/отчёт обновлены |

## LOOP

Раунд 1 — DISCOVER/SPEC/BUILD: удалены заливки полей, строк, бейджей, обычных
кнопок, иконок-кругов и выбора усилий; CI 556/556, 19/19, UI smoke PASS,
скриншоты и установка подтверждены.
Раунд 2 — REVIEW/REPAIR: по отзыву убрана вложенная подложка-панель
`.glassPanel` с отступом 10 pt (фон теперь один на всё окно, скругление 22 и
`.presentationBackground(.clear)`), скриншоты обновлены, повторный CI 556/556,
19/19, UI smoke PASS, установка/подпись/cmp подтверждены. Ремонтов в записи: 1.
