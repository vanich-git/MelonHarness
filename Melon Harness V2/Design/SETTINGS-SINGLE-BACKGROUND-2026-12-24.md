# Один общий фон окна «Настройки»

Дата: 2026-12-24
Запись Specloop: `specs/settings-single-background.md`

## Что изменено

- `Support/GlassTheme.swift`: добавлены прозрачные варианты
  `GlassPillKind.plain`/`.plainDanger` (обычная/опасная кнопка без заливки,
  только hairline-рамка) и `NavigationButtonSurface.plain` (иконка-кнопка с
  тонкой круглой рамкой без постоянной заливки).
- `Views/SettingsStyle.swift`: `settingsPanel`, `settingsRow`, `settingsField`
  теперь только рисуют hairline-рамку без фоновой заливки; `SettingsIconBadge`
  без круга-заливки; новый `SettingsBadge` — прозрачный бейдж с hairline;
  `SettingsEffortPicker` без заливки (выбранный уровень — только ярче текст и
  hairline-рамка).
- `Views/SettingsGlassView.swift`: убраны фоновые заливки у полей ввода
  (API-ключ, Base URL, ручной ID модели, прокси, модель субагентов), выбора
  языка, строки выбранной вкладки меню, круга модели по умолчанию; обычные
  кнопки и крестик переведены на прозрачные варианты.
- `Views/SettingsProvidersTab.swift`, `SettingsMCPTab.swift`,
  `GlassPluginsAndSettings.swift`: бейджи — `SettingsBadge`, строки/поля —
  прозрачные, обычные/опасные кнопки — `.plain`/`.plainDanger`, иконки-кнопки —
  `.plain`, чипы инструментов плагинов и hover-фон карточек убраны, иконки —
  в прозрачных тонких кругах.
- Единственный фон внутри модального окна — сама панель `.glassPanel`;
  заливку сохраняют только первичные accent-кнопки, треки тумблеров и
  временный тост. Функциональность провайдеров/MCP/плагинов/аккаунта не
  менялась.
- Дополнительно по отзыву: убрана внутренняя подложка-панель `.glassPanel`
  с отступом 10 pt; фон `GlassTheme.background` теперь заполняет всё окно
  шириной `sheetSize` и обрезается по скруглению 22 с тонкой рамкой
  (и `.presentationBackground(.clear)` у листа), поэтому на общем фоне окна
  нет второй закруглённой подложки, на которой лежали все элементы.

## Проверки

- `Scripts/ci.sh` (`DERIVED_DATA=/tmp/melon-harness-v2-build`): `BUILD SUCCEEDED`
  без предупреждений Swift, `Проверок: 556 · провалов: 0`, `SELF-TEST PASSED`,
  `BROWSER SELF-TEST PASSED` (19/19), `CI passed`.
- `Scripts/ui-smoke.sh`: `UI smoke passed: app is running`.
- Поиск по файлам настроек: остались только разделители/hairline, внешний
  `.glassPanel`, точка бейджа, accent-кнопки, тумблеры и тост; фоновых
  заливок/`ultraThinMaterial` у элементов нет.
- Скриншоты финальной сборки: `Design/screenshots/settings-account.png`,
  `settings-general.png`, `settings-providers.png`,
  `settings-providers-editor.png`, `settings-plugins.png`, `settings-mcp.png`,
  `settings-provider-load-error.png`.
- Установка: `/Applications/Melon Harness.app`; `codesign --verify --deep
  --strict` — OK; Authority Apple Development: ivankuprin22@icloud.com
  (3H37MHAJF9); Identifier `su.melon.harness.v2`; `cmp` с `dist` — совпадение
  (`f99d0e14c42919f2c9070eb789464369553a5553e57c8bddeb8b8bebade3d449`);
  процесс запущен (PID 3420).
- Swift-файлов новее бинарника `dist` нет.
