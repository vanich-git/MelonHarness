# Melon Harness для Linux

Полнофункциональная десктопная версия Melon Harness для Linux на **Electron 42 + Node.js**:
интерфейс, агентный цикл, плагины и инструменты соответствуют macOS-версии Melon Harness
и контракту DeepSeek Harness 0.3.0-rc5 — **88 канонических имён инструментов и 37 legacy-алиасов**,
панели, настройки, вход по почте, MCP, LSP, субагенты, workflow, удалённое подключение и обновления.

![Melon Harness на Linux](Design/screenshots/linux-hero.png)

## Платформы и архитектуры

| Архитектура | Обозначение | Пакеты |
| --- | --- | --- |
| x86_64 | `x64` | `MelonHarness-<версия>-linux-x64.tar.gz`, `.AppImage`, `.deb` |
| ARM64 | `arm64` | `MelonHarness-<версия>-linux-arm64.tar.gz`, `.AppImage`, `.deb` |
| ARM 32-bit | `armv7l` | `MelonHarness-<версия>-linux-armv7l.tar.gz`, `.AppImage`, `.deb` |

Electron 42 не поставляет Linux `ia32` (32-битный x86): сборка поддерживает `x64`, `arm64`
и `armv7l`; `MELON_LINUX_ARCHS=ia32` завершается понятной ошибкой.

## Что реализовано

### Инструменты и плагины

- **17 плагинов**, как в macOS: `workspace`, `terminal`, `web`, `browser`, `changes`,
  `melonAPI` (ядро), `todo`, `interaction`, `skills`, `subagents`, `deliverables`,
  `pluginManager`, `im`, `mcp`, `ptc`, `lsp`, `computerUse`. Выключение плагина убирает
  его инструменты из схем модели, системного промпта и исполнения; `melonAPI` и
  `pluginManager` — базовые.
- **88 канонических инструментов DeepSeek Harness 0.3.0-rc5**: `glob`, `grep`, `read`,
  `read_image`, `write`, `edit`, `apply_patch`, `str_replace_editor`,
  `document_convert/recalculate/render`, `bash`, `pwsh`, `job_*`,
  `terminal_open/read/send/signal/list/close`, `user_terminal_list/read`, `web_fetch`,
  `web_search`, `stagehand_act/extract/navigate/observe/screenshot/tabs`, `ask_user_question`,
  `exit_plan_mode`, `todo_write`, `present`, `skill`, `plugin_manager`, `plugin_market`,
  `cordis_inspect`, `run_code`, `cua_run_code`, `subagent`, `subagent_fork`, `subagent_oar`,
  `list_subagent_models`, `list_agents`, `send_message`, `wait_agent`, `interrupt_agent`,
  `ralph`, `workflow`, `list_session`, `list_workspace`, `session_send_message`,
  `session_event_read/search/trace`, `session_search/trace`, `list_host`, `change_host`,
  `load_workspace_dependencies`, `team_task_create/get/list/update`,
  `schedule_create/edit/list/view`, `create_goal/get_goal/update_goal`, `lsp`, `enter_worktree`,
  `exit_worktree`, `list_mcp_resource_templates`, `list_mcp_resources`, `read_mcp_resource`,
  `im_history`, `im_members`, `im_read`, `im_read_file`, `im_read_image`, `im_reply`, `im_send`,
  `im_send_file`.
- **37 legacy-алиасов** исполняются для старых чатов и совместимости: `list_files`,
  `read_file`, `search_files`, `write_file`, `edit_file`, `run_command`, `fetch_url`,
  `browser_*`, `office_read`, `show_in_browser`, `mcp_list`, `mcp_call`, `mcp_resources`,
  `mcp_read_resource`, `team_tasks`, `schedule_delete`, `im_list/mark_read/create/delete/sync`,
  `lsp_*`, `worktree_list/create/remove`, `workspace_dependencies`.
- **Файлы:** песочница путей с проверкой symlink'ов (`workspaceWrite`), `fullAccess`,
  `readOnly`; поиск и патчи; редактор файлов до 4 МБ; создание, переименование и удаление;
  git-инициализация из панели «Изменения».
- **Документы:** чтение docx/xlsx/pptx (Node + `unzip`), PDF (`pdftotext`), OCR
  изображений (`tesseract`), конвертация текст/CSV/PDF, пересчёт книг и рендер страниц
  (`soffice`, `pdftoppm`).
- **Терминал и запуск проекта:** bash/pwsh, фоновые задачи с таймаутами и эскалацией
  SIGKILL, постоянные сессии через `script`/PTY с вкладками, вывод без ANSI-мусора.
  В панели «Терминал» есть блок «Запуск»: команда проекта (`npm/pnpm/yarn/bun run dev|start`,
  `cargo run`, `go run .`, `docker compose up`, `python3 manage.py runserver`,
  `python3 -m http.server`, `swift run`), поток вывода, остановка дерева процессов и
  автоматическое открытие локального URL в панели «Браузер».
- **Браузер:** встроенная панель `<webview>`; автоматизация Stagehand в скрытом Chromium:
  навигация (включая `file:`), снимок элементов с `ref` через основной документ,
  same-origin iframe и открытый shadow DOM, клики, ввод, клавиши, прокрутка, ожидание,
  скриншоты, прокси (`browserProxy`).
- **MCP:** stdio и Streamable HTTP (JSON/SSE), OAuth `client_credentials` с кэшем токена,
  инструменты, ресурсы, шаблоны ресурсов, промпты; коннекторы Filesystem, Context7,
  Sequential Thinking, Memory, Playwright; импорт из `~/.codex/config.toml` и
  `~/.claude.json`; установленные бандлы доступны как `<bundle>/<server>`.
- **LSP:** stdio-клиент с Content-Length фреймингом из `lsp.json`: `lsp` (`goToDefinition`,
  `findReferences`, `goToImplementation`, `hover`) и legacy `lsp_diagnostics/hover/definition/symbols/completion`.
- **PTC `run_code`:** JavaScript в `vm` с `console.log`, `callTool`, лимитом 25 вызовов,
  запретом вложенного `run_code`, учётом режима доступа, плана и выключенных плагинов.
- **Субагенты:** полноценный цикл до 8 раундов с инструментами, отдельным чатом и
  сохранением в состоянии; параллельные волны до 32 задач по 4; `send_message`,
  `interrupt_agent`, `wait_agent`; `workflow` исполняет JavaScript с `agent()`,
  `pipeline()`, `parallel()`, `phase()`, `log()`, `args` и проверкой JSON Schema;
  `ralph` и `subagent_oar`.
- **IM-мост и Telegram:** `im.json`, медиа-файлы (`im_send_file`, `im_read_file`,
  `im_read_image`), `im_transport.json` (`type: telegram`, `token`, `api_base`), `im_sync`
  (дедупликация обновлений), отправка `sendMessage`/`sendPhoto`/`sendDocument`; токен не
  выводится в результатах.
- **Worktree и зависимости:** `enter_worktree`/`exit_worktree` (ветка и worktree остаются),
  `worktree_list/create/remove` (грязный worktree не удаляется молча), папки-зависимости
  проекта (`workspace_dependencies`, `load_workspace_dependencies`), видны в промпте.

### Чат, контекст и надёжность

- **Очередь сообщений:** сообщения, отправленные во время работы агента, попадают в
  карточку «В ОЧЕРЕДИ»; кнопки возврата в поле ввода и удаления есть в заголовке и у
  каждой строки раскрытой очереди; после завершения хода очередь отправляется по одному
  сообщению, а при остановке чата его очередь очищается.
- **Команды композера:** `/side [запрос]` создаёт боковой чат (сразу с запросом),
  `/goal [цель]` задаёт цель чата, `/office <задача>` подставляет Office-промпт.
- **Цель и план:** панель цели с кнопками «Готово» и «Убрать», панель утверждения плана
  при Plan Mode; глобальный уровень рассуждений (`Авто/Low/Medium/High`) в выборе модели.
- **Остановка и восстановление:** «Стоп» прерывает текущий bash/pwsh-процесс, очищает
  карточку вопроса и незавершённые вызовы инструментов, отменяет субагентов; при
  следующем запуске незавершённые ходы получают карточку «Запрос прерван».
- **Контекст:** оценка токенов, авто-сжатие при ~80% окна (экстрактивная сводка),
  ручной «Компакт» в поповере лимитов, обрезка длинных результатов инструментов до 12 тыс.
  символов и старых ходов с сохранением системного промпта и последнего хода.
- **Повторы и откаты:** до 3 попыток для 429/5xx/сети с паузой 1.5 с × попытку; откат при
  400 без `stream_options`, `max_tokens`, `tools`/`tool_choice`, `reasoning_effort`; отмена
  уважается.
- **Провайдеры:** Melon API и любое число OpenAI-совместимых шлюзов одновременно; у модели
  провайдера можно задать `contextWindow`, `maxOutputTokens` и `reasoningEffort` (уходят в
  запрос); выбор провайдера не отключает Melon API; при удалении/выключении провайдера
  модель и поток корректно откатываются на Melon API.
- **Модель субагентов** хранится отдельно (Melon API или модель провайдера) и не меняет
  модель активного чата; переключатели инструментов, автопродолжения, уведомлений,
  «Картинки в модель», язык ru/en, контекстное окно, прокси браузера.
- **Надёжность хранилища:** запись `harness.json` атомарная (0600) и отложенная
  (debounce 200 мс, `flush()` на выходе и в тестах); перед записью ротируются три копии
  `harness.json.bak`, `.bak.2`, `.bak.3`. Повреждённый файл сохраняется как
  `harness.corrupt-<ts>.json`, состояние восстанавливается из свежей валидной копии, а
  при запуске показывается уведомление о восстановлении.
- **Обрыв потока:** `streamChat` ограничивает подключение (90 с) и простой потока (60 с),
  сохраняет частичный текст/размышления и предлагает в карточке ошибки «Продолжить»,
  «Повторить» и «Диагностика»; «Продолжить» дописывает ответ с того же места.
- **Диагностика и резервные копии:** экспорт диагностики без секретов (пути данных и
  вложений, список резервных копий, сетевые адреса, версия ядра), резервная копия
  настроек/MCP/расписаний/бандлов/навыков в ZIP и восстановление с проверкой архива;
  в настройках и мастере первого запуска указано, что архив содержит ключи и токены
  (меню «Melon API», «Настройки → Общие → Данные и сеть»).
- **Вложения:** новые изображения сохраняются файлами в `media/attachments/` (path,
  `file://`-URL, mime, размер) и не раздувают `harness.json` base64; старые `dataUrl`
  мигрируют при загрузке и продолжают отправляться vision-моделям; в интерфейсе —
  превью, размер и MIME. Текстовые файлы встраиваются в промпт, чипы, drag & drop и
  вставка изображений из буфера; черновик и вложения хранятся на чат.
- **Озвучка и голосовой ввод:** `speechSynthesis` и Web Speech API (ru-RU) с кнопкой
  микрофона; доступность голосового ввода зависит от системы Chromium.
- **Чистый выход:** `before-quit` ждёт `cleanup()`, снимает фоновые задачи и терминалы,
  отменяет субагентов, закрывает удалённый сервер; незавершённые ходы и субагенты при
  следующем запуске получают карточку «Запрос прерван» и доступны для повтора.

### Интерфейс и интеграции

- **Вход:** при первом запуске без аккаунта и API-ключа показывается экран входа melon.su
  (email OTP, Melon Shield PBKDF2, 2FA, passkey-подсказка); можно войти по API-ключу или
  продолжить без входа.
- **Раскладка и панели:** стойка, сайдбар с проектами/чатами, поиск, непрочитанные с
  бейджами, архив; правая панель «Файлы / Браузер / Изменения / Терминал / Code Review /
  Сессия / Timeline / Документ / Субагент»; панель документа открывается по файловым
  ссылкам в markdown и чипам `present`; Code Review хранит заметки и ссылку на PR GitHub.
- **Чат:** размышления, вызовы инструментов с результатами, промежуточные ответы, карточка
  вопроса с вариантами/мультивыбором/пропуском, цели и задачи, чипы `present`, навигатор
  запросов и подгрузка предыдущих сообщений блоками, очередь, лимиты/контекст/чек-ин.
- **Настройки:** пять вкладок — «Аккаунт» (профиль, лимит, Чек Ин, реферальные ссылки,
  ключ), «Общие» (подключение, модели, субагенты, агент, картинки, язык, контекст, прокси,
  удалённое подключение с QR и устройствами, обновления), «Провайдеры» (лимиты и effort
  моделей), «Плагины» (17 возможностей, установка/удаление бандлов и навыков из папки/ZIP/Git/URL),
  «MCP» (коннекторы, импорт Codex/Claude, серверы, OAuth/Bearer, серверы бандлов только для чтения).
- **Удалённое подключение:** локальный HTTP-сервер с pairing-токеном и отдельными токенами
  устройств (`remote.json`, 0600), QR-код и ссылка, `/api/status`, `/api/message`, `/api/pair`,
  веб-форма отправки сообщения в открытый чат.
- **Импорт диалогов DeepSeek:** `conversations.json` и `mapping`-формат (content.parts) в
  меню «Файл» и «+» композера.
- **Меню и горячие клавиши:** новый чат, открыть проект, настройки, командная палитра
  (Ctrl/Cmd+K), импорт/экспорт (DeepSeek и JSON-чат), история, панели 1–5, отправка,
  остановка, непрочитанное, режим чата, голосовой ввод, озвучка, боковой чат,
  сжатие/очистка, архив, меню «Melon API» (подключение, диагностика, резервные копии,
  документация, выбор модели).
- **Интерфейс и доступность:** командная палитра (Ctrl/Cmd+K) с поиском действий,
  мастер быстрого старта при первом запуске (скрыт в smoke-тестах), видимый бейдж
  «Только чтение», подтверждение удаления файла, бейдж «риск» у разрушительных
  bash/pwsh-команд, «Данные и сеть» в настройках (пути, адреса, предупреждение о ключах
  в копии и отсутствии TLS у удалённого подключения), глобальный `:focus-visible`,
  ловушка фокуса и Esc для оверлеев, поддержка `prefers-reduced-motion` и
  `prefers-reduced-transparency`, минимальный размер подписей 11 px, более контрастные
  вторичные цвета и облегчённый blur. Стриминг обновляется ~30 кадров/с точечно,
  `state:changed` схлопывается через `requestAnimationFrame`, позиция чтения истории
  сохраняется, есть кнопка «Вниз» и `content-visibility` для длинных чатов.
- **Отзывчивый main-процесс:** `grep`/`glob`, чтение Office/PDF/OCR, конвертация и
  рендер документов, worktree/git, клонирование бандлов и Computer Use выполняются
  асинхронно (CUA — в worker-потоке, без `spawnSync` в основном процессе) с отменой
  дочерних процессов по `ctx.signal`.
- **Обновления:** манифест `https://github.com/vanich-git/MelonHarness/releases/latest/download/latest-linux.json`,
  проверка при запуске и раз в час, янтарная кнопка, SHA-256 и размер, безопасный
  AppImage-самообновлятор и установка `tar.gz` для каталоговых/универсальных установок
  (проверка размера/SHA-256, распаковка и атомарная замена через swap-скрипт), очистка
  старых временных папок. Загрузка идёт только с HTTPS-хостов GitHub Releases
  (`github.com`, `objects.githubusercontent.com`, `release-assets.githubusercontent.com`).
- **Ядро DeepSeek Harness (обновляемый манифест):** встроенный манифест ядра
  (`version 2.1.0`, приложение `0.3.0`, 17 плагинов, 88 канонических инструментов)
  и `CoreUpdateService` (`src/main/core.js`) — паритет с macOS-слоем
  `CoreManifest`/`CoreRegistry`/`CoreUpdateService`. Состояние хранится в
  `core-state.json` (0600): установленное ядро, URL `core.json`, последняя проверка.
  `mergeManifest` объединяет входящий манифест с встроенным: названия, иконки, подписи
  и списки инструментов плагинов читаются из ядра, новые инструменты добавляются к
  встроенным, но встроенные инструменты не удаляются, а неизвестные id плагинов
  игнорируются до обновления приложения. Через реестр инструментов, системный промпт и
  вкладку «Плагины» обновление метаданных сразу меняет карточки плагинов и набор схем
  `function calling`; обработчики новых инструментов приходят только с обновлением
  приложения. При запуске встроенное ядро новее установленного применяется
  автоматически. Удалённый `core.json` проверяется `setUpdateURL` →
  `checkForUpdates` → `applyAvailable` (schema 1, версия, `minAppVersion`, SHA-256 для
  `downloadURL`); обновление приложения по-прежнему идёт через `latest-linux.json`
  из GitHub Releases и AppUpdater, а не через `downloadURL` манифеста ядра. Как и в macOS, отдельного блока
  ядра в настройках нет; методы доступны контроллеру и IPC-каналам
  `core:set-url`, `core:check`, `core:apply`.

### Отличия платформы Linux

- Это отдельная реализация на Electron/JavaScript, а не форк SwiftUI-кода macOS: общий
  контракт инструментов, сценарии и дизайн, но не общий исходный код.
- `cua_run_code` использует X11-утилиты (`xdotool`, `wmctrl`, `scrot`/`import`/
  `gnome-screenshot`); в Wayland без XWayland возможности ограничены.
- Автоматизация Stagehand работает в скрытом Chromium с одной встроенной страницей;
  встроенная панель «Браузер» — `<webview>`.
- Голосовой ввод зависит от Web Speech API Chromium; озвучка использует системные голоса
  `speechSynthesis`.
- Редактор файлов — до 4 МБ, с номерами строк, лёгкой подсветкой синтаксиса, поиском
  (Ctrl+F) и сохранением (Ctrl+S); документы PDF/Office открываются текстом/PNG или во
  внешнем приложении (аналог Quick Look ограничен).
- `run_code` выполняет JavaScript и синхронные `callTool` в отдельном worker-потоке
  (SharedArrayBuffer RPC с основным процессом; `vm` не является границей безопасности);
  `workflow` исполняет скрипт в основном процессе и пока работает в foreground-режиме.
- Локализация ru/en хранит выбор языка; как и в macOS-версии, длинные подсказки и
  сообщения инструментов остаются на русском.
- Официальные облачные коннекторы DSH (Linear, Notion и др.) подключаются как обычные
  MCP-серверы; отдельных OAuth-мастеров нет (поддерживается `oauth` client_credentials).

### Оптимизация, стабильность и безопасность (0.3.0)

- **Журналы и дочерние процессы.** Ротация `logs/melon-harness.log` (5 МБ × 3),
  перехват `uncaughtException`/`unhandledRejection`, кнопка «Журнал» в карточках ошибок
  и диагностике. Запущенные процессы (bash, jobs, терминал, MCP/LSP, run_code) получают
  отдельную группу и регистрируются в `children.json`; при выходе и на следующем старте
  они завершаются.
- **Секреты и резервные копии.** API-ключи и токены MCP хранятся в libsecret
  (`secret-tool`) при наличии, иначе в `secrets.json` с правами `0600`; `harness.json`
  и `mcp.json` содержат только несекретные поля. Резервную копию можно зашифровать
  паролем (AES-256-GCM + scrypt, сигнатура `MELONBK1`), обычный ZIP остаётся совместимым.
- **Обновления.** `latest-linux.json` поддерживает отдельную подпись Ed25519 (публичный ключ
  встроен в `src/main/updater.js`); подписанный манифест с неверной подписью отклоняется,
  неподписанный принимается для совместимости. `scripts/make-linux-manifest.js` подписывает
  манифест ключом `scripts/linux-manifest-signing-key.pem` или `MELON_MANIFEST_PRIVATE_KEY`;
  приватный ключ не публикуется (добавлен в `.gitignore`) и не входит в пакет.
- **Агент.** Параллельные read-only вызовы инструментов (до 3, порядок результатов
  сохраняется), пул MCP/LSP-сессий (TTL 180 с, перезапуск после падения, `closeAll` при
  смене проекта/выходе), ограничение вывода инструмента 48 КБ с полным файлом в
  `media/tool-outputs/<id>.txt` и кнопкой «Открыть полный вывод», настраиваемый лимит
  шагов 1–64 (по умолчанию 32), необязательное LLM-сжатие контекста (`llmCompact`, по
  умолчанию выключено; при сбое — экстрактивная сводка), общий таймаут запроса к модели
  15 минут, детерминированная сериализация тела запроса для кэша промпта, метрики
  запросов/ретраев/таймаутов и последних шагов в диагностике, TTL кэша моделей 5 минут.
- **Интерфейс и производительность.** Секционные сигнатуры `renderAll` без перерисовки
  неизменных областей, сохранение прокрутки/фокуса/полей настроек, подсветка кода и
  кнопка копирования в markdown, поиск по сообщениям с подсветкой и фильтрами
  проектов/дат (до 200 совпадений), поиск в чате (Ctrl/Cmd+F), сохранение позиции окна
  в `window.json`, масштаб интерфейса 90–130%, минимальный размер подписей 12 px,
  сокращённые backdrop-фильтры (≤3), сворачивание в трей, горячие клавиши и шпаргалка
  в командной палитре, голосовой ввод с понятным статусом, доступность строк/меню
  (клавиатура, `aria-current`, `aria-live`), восстановление renderer при
  `render-process-gone` и уведомление при `unresponsive`.

## Дополнительные зависимости Linux

Приложение работает без них, но отдельные инструменты требуют системные утилиты:

- `git` — панель «Изменения», worktree;
- `util-linux` (`script`) — постоянный терминал;
- `unzip` — чтение docx/xlsx/pptx;
- `poppler-utils` (`pdftotext`, `pdftoppm`) — PDF-текст и рендер страниц;
- `libreoffice` (`soffice`) — конвертация/пересчёт/рендер офисных документов;
- `tesseract` — OCR изображений;
- `xdotool`, `wmctrl`, `scrot` или `imagemagick`/`gnome-screenshot` — Computer Use;
- `pwsh` — инструмент PowerShell;
- `node`/`npx` — коннекторы MCP, запускающие npx-пакеты.

## Универсальный установщик для всех дистрибутивов Linux

Для установки на любой glibc-дистрибутив Linux (Debian/Ubuntu, Fedora/RHEL/Rocky/Alma,
openSUSE, Arch/Manjaro и др.) без привязки к формату пакетов собираются два файла:

- **`MelonHarness-<версия>-linux-universal-installer.run`** — автономный офлайн-установщик
  (~347 МБ): внутри архивы `tar.gz` для `x64`, `arm64` и `armv7l`; сам определяет
  архитектуру (`uname -m`), проверяет SHA-256 и размер, устанавливает приложение,
  создаёт команду `melon-harness` и ярлык в меню приложений. FUSE, `apt`/`dnf`/`pacman`
  и root для пользовательской установки не нужны.
- **`MelonHarness-<версия>-linux-installer.sh`** — лёгкий онлайн-установщик: скачивает
  нужный `tar.gz` из GitHub Releases (`releases/download/v<версия>/...`), проверяет SHA-256 и устанавливает тем же способом.

```bash
chmod +x MelonHarness-0.3.0-linux-universal-installer.run
./MelonHarness-0.3.0-linux-universal-installer.run                 # для текущего пользователя
sudo ./MelonHarness-0.3.0-linux-universal-installer.run --system   # для всех пользователей
./MelonHarness-0.3.0-linux-universal-installer.run --check         # проверить окружение
./MelonHarness-0.3.0-linux-universal-installer.run --dry-run       # показать план
./MelonHarness-0.3.0-linux-universal-installer.run --uninstall     # удалить приложение
./MelonHarness-0.3.0-linux-universal-installer.run --uninstall --purge
```

Пользовательская установка: `~/.local/share/melon-harness`, `~/.local/bin/melon-harness`,
`~/.local/share/applications/melon-harness.desktop` и иконка в
`~/.local/share/icons/hicolor/512x512/apps/`. Системная (`--system`): `/opt/melon-harness`,
`/usr/local/bin/melon-harness`, `/usr/share/applications/melon-harness.desktop`; для
`chrome-sandbox` выставляется setuid root, если установка выполняется от root.

Параметры: `--user`, `--system`, `--dir <путь>`, `--no-desktop`, `--no-link`,
`--from-file <MelonHarness-<версия>-linux-<arch>.tar.gz>`, `--arch x64|arm64|armv7l`,
`--dry-run`, `--check`, `--uninstall`, `--purge`, `--version`, `--help`. Данные
приложения (`~/.config/melon-harness`) при обновлении и удалении сохраняются.

Ограничения: нужен glibc-дистрибутив (в Alpine Linux с musl требуется пакет glibc);
библиотеки Electron (`libgtk-3`, `libnss3`, `libgbm`, `libasound2` и др.) должны быть
установлены — установщик проверяет их через `ldconfig` и подсказывает команду для
`apt`/`dnf`/`pacman`/`zypper`/`apk`. В контейнерах и под root приложение запускается с
`--no-sandbox` автоматически; при ограничениях user namespaces можно добавить
`--no-sandbox` вручную.

## Сборка и публикация

```bash
npm install
npm test                 # 124 теста
npm run dist:linux       # tar.gz + AppImage + deb для x64, arm64, armv7l
npm run release:linux    # сборка + latest-linux.json + .sha256 + универсальный установщик
npm run universal:linux  # только универсальный установщик из готовых tar.gz в dist/
```

Переменные окружения:

- `MELON_LINUX_ARCHS="x64 arm64 armv7l"` — набор архитектур;
- `MELON_LINUX_TARGETS="tar.gz AppImage deb"` — набор форматов;
- `MELON_LINUX_OUT=/path` — папка вывода (по умолчанию `dist/`);
- `MELON_UPDATE_BASE_URL=https://github.com/vanich-git/MelonHarness/releases/download/v<версия>` — база ссылок в `latest-linux.json`;
- `MELON_GITHUB_REPO=vanich-git/MelonHarness` — репозиторий GitHub Releases;
- `MELON_RELEASE_NOTES` — заметки к версии в манифесте;
- `MELON_SKIP_UNIVERSAL=1` — не собирать универсальный установщик в `release:linux`
  (например, если собирается неполный набор архитектур/форматов).

Публикация: создайте GitHub Release с тегом `v<версия>` в `vanich-git/MelonHarness` и
загрузите в него `latest-linux.json`, `MelonHarness-<версия>-linux-*` и универсальный
установщик (`-universal-installer.run` и `-installer.sh`) вместе с `.sha256`:

```bash
gh release create "v0.3.0" --repo vanich-git/MelonHarness \
  --title "Melon Harness 0.3.0" --notes-file ../docs/releases/v0.3.0.md dist/*
```

Манифест `latest-linux.json` читается по адресу `releases/latest/download/latest-linux.json`,
поэтому релиз должен быть последним (не pre-release). Если версия уже опубликована,
поднимите `version` в `package.json` (остальные подписи версии берутся из неё) и
пересоберите пакеты — иначе установленные копии не увидят обновление.

## Запуск

```bash
chmod +x MelonHarness-0.3.0-linux-x64.AppImage
./MelonHarness-0.3.0-linux-x64.AppImage

# portable
tar -xzf MelonHarness-0.3.0-linux-x64.tar.gz
./MelonHarness-0.3.0-linux-x64/melon-harness

# Debian/Ubuntu
sudo apt install ./MelonHarness-0.3.0-linux-x64.deb
```

Нужны GTK3/NSS/GBM/ALSA (`libgtk-3-0`, `libnss3`, `libgbm1`, `libasound2`/`libasound2t64`);
`.deb` ставит зависимости автоматически. Под root/в контейнере — `--no-sandbox`.

Данные: `~/.config/melon-harness/` (`MELON_HARNESS_HOME`), рабочая область по умолчанию —
`~/Melon Harness` (`MELON_HARNESS_WORKSPACE`). `harness.json`, `mcp.json`, `account.json`,
`im.json`, `im_transport.json`, `lsp.json`, `remote.json` пишутся с правами `0600`.

## Проверка

- `npm test` — **110/110** тестов: контракт 88 канонических имён и 37 алиасов, ядро и `core.json`
  (валидация, merge, `core-state.json`, удалённое обновление метаданных), инструменты и
  песочница, агентный цикл с SSE, субагенты, workflow, очередь/контекст/сжатие, LSP (mock
  stdio), MCP stdio/HTTP/OAuth/бандлы, IM-медиа и Telegram (mock), удалённое подключение,
  DeepSeek-импорт, аккаунт OTP, обновления (включая tar.gz-манифест и каталоговую
  установку), хранилище (ротация копий, восстановление, debounce, файловые вложения и
  миграция base64), обрыв потока с частичным ответом и «Продолжить», запуск проекта
  (RunManager), диагностика и резервные копии, остановка bash и очистка очереди,
  отмена асинхронных инструментов и CUA в worker, сборка и установка универсального
  установщика, оптимизация (redaction/гидратация секретов, шифрование резервных копий,
  подпись Ed25519 манифеста, окно/дисплеи, журнал и дочерние процессы, батчи
  read-only инструментов, общий таймаут модели, кэши контроллера/расписаний, worker
  `run_code`, лимит шагов и прогресс, 48 КБ вывод инструментов, подсветка кода,
  поиск по сообщениям/фильтры/настройки/шпаргалка), а также статические и DOM-проверки
  доверия/доступности renderer.
- Smoke-тест Electron под Linux (Ubuntu 24.04, Xvfb): собранные `x64` `.tar.gz` и
  `.AppImage` — **31/31** проверка (renderer, стейт и топбар, вход без ключа, настройки и
  вкладки, лимиты, документ по ссылке, панель сессии, модель, файлы, терминал и команда,
  панель запуска, чат, очередь и её кнопки, цель, внешние ссылки).
- Живой манифест `https://github.com/vanich-git/MelonHarness/releases/latest/download/latest-linux.json`
  проверяется встроенным `AppUpdater` (read-only): для установленной версии возвращает
  `uptodate`, для более новой — `available`.
- Универсальный установщик проверен в Ubuntu 24.04 Docker: `--check`, пользовательская
  и системная установка (`--system`), `--from-file`, удаление, онлайн-установка из GitHub Releases
  и запуск установленного приложения (smoke 31/31); модульный тест сборки установщика входит
  в `npm test`.
- В пакетах проверяется отсутствие AppleDouble `._*`.

## Структура

```
src/main/main.js          Electron: окно, IPC, меню, hotkeys, smoke-test
src/main/preload.js       contextBridge с allowlist IPC-каналов
src/main/app-controller.js состояние, агентный цикл, очередь, контекст, субагенты, workflow
src/main/core.js           манифест ядра, merge, core-state.json, удалённые обновления
src/main/llm.js           SSE, повторы/откаты, контекст, вложения, выбор модели/провайдера
src/main/tools.js         88 канонических инструментов + 37 legacy-алиасов
src/main/run.js           запуск команды проекта, поток вывода, локальный URL, стоп
src/main/maintenance.js   диагностика без секретов и резервные копии ZIP
src/main/lsp.js           LSP stdio-клиент
src/main/mcp.js           MCP stdio/HTTP, OAuth, коннекторы, импорт Codex/Claude
src/main/bundles.js       бандлы (папка/ZIP/Git/URL), маркетплейс, исключения версий
src/main/remote.js        локальный HTTP-сервер подключения
src/main/deepseek-import.js импорт conversations/mapping
src/main/account.js       Melon Shield, email OTP, сессия и бонус
src/main/terminal.js      постоянный терминал (script/PTY)
src/main/browser.js       автоматизация скрытого Chromium
src/main/updater.js       манифест, версии, SHA-256, AppImage и tar.gz-обновление
src/main/store.js         атомарное хранилище 0600, ротационные копии и файловые вложения
src/renderer/             интерфейс (app.js + parity.js), vendor/qrcode.js
scripts/                  сборка, манифест, релиз, универсальный установщик
tests/                    node:test (96 тестов) и mock-фикстуры
```
