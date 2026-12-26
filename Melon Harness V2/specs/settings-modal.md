# SpecLoop record — модальное окно «Настройки»

Дата: 2026-12-24
Задача: сделать модальное окно «Настройки» с левым меню «Аккаунт», «Общие»,
«Провайдеры», «Плагины», «MCP»; подключение пользовательских OpenAI-совместимых
API-шлюзов; перенести плагины в окно настроек и убрать кнопку «Плагины» слева над
«Настройками». Скилл: `specloop`.
Базлайн: `specs/release-readiness-audit-2.md` (513 проверок, 2 ремонта,
установленная сборка `0169da9d…`). Режим: обычный (не strict); независимый
ревьюер недоступен — self-review. Ревизия VCS: `Melon Harness V2` не
git-репозиторий.

## SPEC

### Цель
Единое модальное окно «Настройки» по образцу референса: заголовок «Настройки»,
кнопка «Открыть файл конфигурации» и крестик справа, слева меню из пяти пунктов,
справа содержимое выбранного раздела. Плагины управляются из вкладки «Плагины»,
отдельная кнопка на левой рейке убирается. Вкладка «Провайдеры» позволяет
подключать собственные API-шлюзы, не ломая аккаунт melon.su. Вкладка «MCP»
позволяет редактировать серверы `mcp.json`.

### Область и инварианты
- `Views/SettingsGlassView.swift`, `Views/SettingsProvidersTab.swift`,
  `Views/SettingsMCPTab.swift`: новое модальное окно и вкладки.
- `Views/GlassPluginsAndSettings.swift`: существующий `PluginsGlassView`
  переиспользуется во вкладке «Плагины»; старый `APISettingsGlassView` заменён
  разделами нового окна.
- `Models/Models.swift`: `SettingsTab`, `AppConfig.melonBaseURL`,
  `AppConfig.melonAPIKey`, удаление `MainPane.plugins`.
- `App/AppModel*.swift`, `Services/MCPService.swift`: состояние настроек,
  провайдеры, развязка аккаунта и активного шлюза, файловые операции MCP.
- `Views/GlassRootView.swift`, `App/V2App.swift`, `Views/RightBarViews.swift`:
  удаление кнопки/панели «Плагины», переходы в нужные вкладки настроек.
- V1 и `/Volumes/Z Slim/New API` не изменяются.

### Требования (стабильные ID)
- **R-01 Модальное окно «Настройки».** Заголовок «Настройки», кнопка «Открыть
  файл конфигурации» (`harness.json`), крестик закрытия; слева меню «Аккаунт»,
  «Общие», «Провайдеры», «Плагины», «MCP» с подсветкой выбранного пункта;
  переключение вкладок, закрытие через состояние модели. `openIntegration()` и
  `openAPISettings()` открывают вкладку «Общие», `openSettings()` — «Аккаунт».
- **R-02 Плагины внутри настроек.** Кнопка «Плагины» на левой рейке над
  «Настройками» удалена; `MainPane.plugins` и пункт меню ⌘6 удалены; строка
  «Плагины» в настройках проекта открывает «Настройки → Плагины». Панель
  плагинов (ядро, карточки, навыки, обновление/совместимость) полностью
  доступна во вкладке «Плагины».
- **R-03 Провайдеры и пользовательские шлюзы.** Вкладка «Провайдеры» содержит
  встроенный Melon API и сохранённые профили провайдеров: добавление,
  редактирование, удаление, подключение, проверка Base URL/ключа. Профили
  сохраняются в `harness.json` (`providers`). Бэкенд аккаунта melon.su
  развязан с активным шлюзом через `melonBaseURL`; при активном пользовательском
  провайдере синхронизация/выход аккаунта не перезаписывают его ключ и не
  подмешивают бонусные модели; ключ Melon запоминается в `melonAPIKey` для
  возврата к встроенному шлюзу. Существующая проверка R17 сохраняется.
- **R-04 Вкладка MCP.** Список серверов из `mcp.json` с включением/выключением,
  добавлением, редактированием и удалением; валидация ID/команды/URL; список
  серверов из бандлов только для чтения; кнопка «Открыть mcp.json»; сохранение
  атомарно с правами 600. `MCPService` получает файловые read/write helpers,
  существующее чтение и слияние с бандлами не ломается.
- **R-05 Прежние возможности настроек.** Аккаунт (вход, бонус, чек-ин, выход),
  общие настройки (API-ключ, Base URL, проверка, удаление ключа, инструменты,
  модель по умолчанию и ручной ID, уведомления, язык, модель субагентов,
  картинки, прокси браузера, быстрый старт, ссылки, приватность) сохранены в
  соответствующих вкладках; mock-аккаунт self-test проходит без регрессий.
- **R-06 Проверка, установка, документация.** Сборка без предупреждений Swift;
  `ci.sh` (build + self-test + browser self-test 19/19); `ui-smoke.sh`;
  установка в `/Applications`, `codesign --verify --deep --strict`, `cmp` с
  `dist`; скриншот окна «Настройки»; README, `Design/selftest-headless.log`,
  отчёт обновлены.

### Вне рамок
- Новые инструменты агента, изменение протокола Melon API, OAuth-редактор для
  MCP (существующие поля `oauth` сохраняются без изменения), notarization и
  удалённый CI.

### Критерии приёмки
1. R-01…R-05 подтверждены кодом, сборкой и проверками self-test.
2. `Scripts/ci.sh`: build PASS, self-test ≥ 513 проверок (0 провалов), browser
   self-test 19/19, `CI passed`.
3. `Scripts/ui-smoke.sh` PASS; демо-скриншот окна «Настройки» сохранён.
4. Приложение установлено в `/Applications/Melon Harness.app`, подпись валидна,
   бинарник совпадает с `dist`, процесс запущен.
5. README, `Design/selftest-headless.log` и отчёт обновлены.

### План проверок
- Обязательные: `Scripts/ci.sh`, `Scripts/ui-smoke.sh`, `codesign --verify
  --deep --strict`, `cmp` с `dist`, скриншот окна «Настройки».
- Дополнительные: новые проверки self-test (вкладки настроек, провайдеры,
  развязка аккаунта, MCP CRUD/валидация/права файла), поиск остатков
  `showAPISettings`/`MainPane.plugins`, чтение изменённых фрагментов.

### Критерии завершения
SPECLOOP PASS при выполнении всех критериев на финальном состоянии.

## EVIDENCE

### Изменения по требованиям
| ID | Изменения | Файлы |
|---|---|---|
| R-01 | Новое модальное окно «Настройки»: шапка с «Открыть файл конфигурации» и закрытием, левое меню из пяти вкладок, прокручиваемый контент; `showSettings`/`settingsTab`/`openSettings(tab:)`/`closeSettings()`; `openIntegration()`/`openAPISettings()` → «Общие», `openSettings()` → «Аккаунт»; кнопка открывает `harness.json` через `save()+flush()` | `Views/SettingsGlassView.swift`, `Models/Models.swift`, `App/AppModel.swift`, `App/AppModel+Plugins.swift`, `App/AppModel+Maintenance.swift`, `Views/GlassRootView.swift`, `Views/GlassPluginsAndSettings.swift` |
| R-02 | `PluginsGlassView` встроен во вкладку «Плагины»; кнопка на стойке удалена; `MainPane.plugins` и пункт меню ⌘6 удалены; строка настроек проекта открывает `Настройки → Плагины`; подсказки обновлены | `Views/GlassPluginsAndSettings.swift`, `Views/GlassRootView.swift`, `App/AppModel+Plugins.swift`, `Models/Models.swift`, `App/V2App.swift`, `Views/RightBarViews.swift`, `App/AppModel+Agent.swift` |
| R-03 | Вкладка «Провайдеры»: встроенный Melon API, профили (добавить/изменить/удалить/подключить), валидация; `melonBaseURL`/`melonAPIKey` в `AppConfig`; аккаунт использует `melonBaseURL`; ключ/бонусные модели не трогаются при пользовательском шлюзе; возврат на Melon API восстанавливает ключ | `Views/SettingsProvidersTab.swift`, `Models/Models.swift`, `App/AppModel.swift`, `App/AppModel+Account.swift`, `App/AppModel+Maintenance.swift`, `App/AppModel+SelfTest.swift` |
| R-04 | Вкладка «MCP»: CRUD серверов `mcp.json`, переключатель, форма stdio/HTTP (ID, название, URL, команда, аргументы, env, токен, cwd), серверы бандлов только для чтения, «Открыть mcp.json», валидация, атомарная запись с правами 600; `MCPService` helpers; очистка временного файла в self-test | `Views/SettingsMCPTab.swift`, `App/AppModel+MCPSettings.swift`, `Services/MCPService.swift`, `App/AppModel+SelfTest.swift` |
| R-05 | Аккаунт/бонус/ключ/модель/интерфейс/быстрый старт/ссылки/приватность перенесены в «Аккаунт» и «Общие»; mock-аккаунт self-test проходит; старые проверки сохранены | `Views/SettingsGlassView.swift`, `Views/GlassPluginsAndSettings.swift`, `App/AppModel+SelfTest.swift` |
| R-06 | Проверки, снимки всех пяти вкладок, установка, подпись, `cmp`, документация; надёжный захват окна-листа/неактивного окна | `README.md`, `Design/selftest-headless.log`, `Design/SETTINGS-2026-12-24.md`, `Design/screenshots/settings-*.png`, `Support/GlassTheme.swift`, `Views/GlassRootView.swift` |

### Результаты проверок (финальное состояние)
- `Scripts/ci.sh` (`DERIVED_DATA=/tmp/melon-harness-v2-build`): `BUILD SUCCEEDED`
  (предупреждений Swift нет; только ожидаемое `appintentsmetadataprocessor`),
  `Проверок: 532 · провалов: 0`, `SELF-TEST PASSED` (532/532),
  `BROWSER SELF-TEST PASSED` (19/19), `CI passed`.
- `Scripts/ui-smoke.sh`: `UI smoke passed: app is running`.
- Скриншоты финальной сборки (демо, `--open-integration --settings-tab ...`):
  `Design/screenshots/settings-account.png` (1800×1280),
  `settings-general.png`, `settings-providers.png`, `settings-plugins.png`,
  `settings-mcp.png`; визуально проверены шапка, меню, выбранная вкладка,
  контент и отсутствие кнопки «Плагины» на стойке.
- Установка: `/Applications/Melon Harness.app`; `codesign --verify --deep
  --strict` — OK, Authority Apple Development: ivankuprin22@icloud.com
  (3H37MHAJF9), Identifier `su.melon.harness.v2`; `cmp` с `dist` — совпадение
  (`d2cd48fc2f9cae7eefc4b852c8f66fc4fd392c120059322dd06c519b0c1f6cf2`);
  процесс запущен (PID 69853).
- Swift-файлов новее бинарника `dist` нет.

### Отпечатки изменённых файлов (SHA-256, начало)
- `Views/SettingsGlassView.swift` — `ab6bb4623eba…`
- `Views/SettingsProvidersTab.swift` — `5a7680c785b3…`
- `Views/SettingsMCPTab.swift` — `b8ec1afd0016…`
- `Views/GlassPluginsAndSettings.swift` — `501c46993f3d…`
- `Views/GlassRootView.swift` — `fa863a3df3b8…`
- `Views/RightBarViews.swift` — `421b57a6bfdb…`
- `App/AppModel.swift` — `ae60325d5850…`
- `App/AppModel+Account.swift` — `69bdef8b64fd…`
- `App/AppModel+Maintenance.swift` — `082064c72908…`
- `App/AppModel+Plugins.swift` — `6430f25e97bd…`
- `App/AppModel+MCPSettings.swift` — `1f9e3f39f9e0…`
- `App/AppModel+SelfTest.swift` — `90c18d068664…`
- `App/V2App.swift` — `454e3b7ee5ed…`
- `Models/Models.swift` — `210f7c9c6c9e…`
- `Services/MCPService.swift` — `9a5639fbeb53…`
- `Support/GlassTheme.swift` — `1e24f60ab1b6…`
- `Support/V2Utilities.swift` — `95eb1044831a…`
- `Design/selftest-headless.log` — `0ba953aeb624…`
- `README.md` — `3b50df2c528c…`

### Неопределённости
- Живой вход melon.su, живой Melon API и реальный пользовательский шлюз не
  проверялись (mock).
- OAuth-поля MCP-серверов сохраняются, но не редактируются в UI (вне рамок).
- Скриншоты сняты в демо-режиме: экран аккаунта показывает состояние без
  входа; заполненный аккаунт проверяется логикой и self-test.

## REVIEW

Ревьюер: **self-review** (один агент; независимый контекст-ревьюер не
предоставлялся; strict не запрашивался). Проверены фактические файлы, вывод
CI, логи, скриншоты всех вкладок, установка и подпись.

| ID | Статус | Подтверждение |
|---|---|---|
| R-01 | PASS | `SettingsGlassView` с пятью вкладками, шапкой и кнопкой файла; self-test «Настройки открываются на вкладке «Общие»», «Окно настроек закрывается», «Настройки по умолчанию открывают «Аккаунт»»; скриншоты |
| R-02 | PASS | Кнопки «Плагины» на стойке нет (скриншот main + `GlassRootView`); `MainPane.plugins`/⌘6 удалены; `PluginsGlassView` во вкладке (скриншот `settings-plugins.png`); self-test вкладки «Плагины» |
| R-03 | PASS | `SettingsProvidersTab`, `saveProviderProfile(id:…)`, `applyProviderProfile`, `applyMelonProvider`, `melonBaseURL`/`melonAPIKey`; self-test: валидация URL/ключа, сохранение/редактирование/подключение/удаление, независимость ключа и бонусов; скриншот `settings-providers.png` |
| R-04 | PASS | `SettingsMCPTab`, `AppModel+MCPSettings`, `MCPService.fileServers/saveServers/validate`; self-test: сохранение, права 600, переключатель, редактирование, upsert, отклонение без команды/URL и с плохим URL, удаление; скриншот `settings-mcp.png` |
| R-05 | PASS | Аккаунт и общие панели в `SettingsGlassView`; 532/532 self-test включая прежние проверки аккаунта и R17 |
| R-06 | PASS | `CI passed` (build 532/532, 19/19), UI smoke PASS, скриншоты 5 вкладок, установка/подпись/cmp PASS, README/лог/отчёт обновлены |

Критерии приёмки: все PASS. Открытых FAIL/BLOCKED нет.

## LOOP

Раунд 1 — DISCOVER/SPEC/BUILD: реализованы R-01…R-05, первый полный CI прошёл
(532/532, 19/19).
Раунд 2 — REVIEW/REPAIR: исправлено размещение статуса подключения на вкладке
«Провайдеры» (перенесён в шапку, чтобы не путать с панелью Melon API) —
ремонт 1; исправлен захват окна-листа/неактивного окна для скриншотов
(`SheetPresentationWindow`, `orderFrontRegardless`) — ремонт 2.
Финальный CI и UI smoke прошли на финальном состоянии; ремонтов всего: 2
(базлайн прошлого аудита: 2).
