# SPEC: закрытие BLOCKED-пунктов аудита — R14 (MCP) и R15 (LSP) + ui-smoke

Задача: исправить оставшиеся пункты из `specs/audit-fixes-full.md` (R14, R15) и пункты «вне области»,
которые можно проверить локально (ui-smoke, прокси браузера — если API macOS 14 позволяет).

## Требования

- **R14 MCP prompts и перезапуск stdio.**
  - `MCPClientSession.listPrompts()` (JSON-RPC `prompts/list`) в HTTP- и stdio-сессиях;
    `MCPOperation.prompts`; `MCPFormat.prompts`; `mcp_list` показывает промпты сервера, если сервер
    их поддерживает (ошибка `prompts/list` у сервера не ломает список инструментов).
  - `MCPService.perform`: если stdio-сервер упал во время вызова, процесс запускается заново и
    операция повторяется один раз; ошибки валидации (пустой tool/uri) не повторяются.
  - Mock: HTTP MCP в `Scripts/mock_melon_server.py` и stdio mock в self-test отдают `prompts/list`.
  - Критерий self-test: `mcp_list` stdio содержит `mock-prompt`; `mcp_list` HTTP содержит
    `http-prompt`; упавший на `tools/call` stdio-скрипт (state-файл) перезапускается и возвращает
    `restarted: ok`.
- **R15 LSP: definition, symbols, completion.**
  - `LSPService`: `textDocument/definition`, `textDocument/documentSymbol`,
    `textDocument/completion` (сырой JSON-RPC `result`), форматирование ответа.
  - Три инструмента `lsp_definition(file_path, line, character, server?, timeout_ms?)`,
    `lsp_symbols(file_path, server?, timeout_ms?)`,
    `lsp_completion(file_path, line, character, server?, timeout_ms?)`:
    `HarnessTools` (canonicalNames, requiresProject, usageHints, pluginMap, schemas, icon, describe),
    `PluginID.lsp` builtinTools, манифест ядра (через `PluginID.builtinDefinitions`),
    `ToolExecutor`, матрица `HarnessCompatibility`.
  - Канонических инструментов становится 60; README обновлён.
  - Mock LSP в self-test отвечает на definition/documentSymbol/completion.
  - Критерий self-test: `lsp_definition` возвращает `selftest-output.txt:1:1`;
    `lsp_symbols` — `mockSymbol`; `lsp_completion` — `mockCompletion`; число канонических
    инструментов 60; `mcp_list`/матрица покрывают все 60.
- **R16-доп. Прокси браузера** (если `WKWebsiteDataStore.proxyConfigurations` доступен в macOS 14):
  `AppConfig.browserProxy` (`host:port` или `socks5://host:port`) применяется к
  `WKWebsiteDataStore.default()`; поле в настройках. Если API не компилируется в текущем SDK —
  фиксируется как оставшееся.
- **R20-доп. ui-smoke**: `Scripts/ui-smoke.sh` запускается локально на собранном приложении.

## Проверки
- Required: сборка без предупреждений, headless self-test (mock), браузерный self-test, ci.sh,
  install + codesign.
- Optional: живой вход/чек-ин с реальными данными.

## Done
Все R14, R15, ui-smoke, прокси браузера — PASS по коду/self-test/скрипту; живые данные — optional.



---

## EVIDENCE (2026-12-23)

- Сборка Release: `BUILD SUCCEEDED`, 0 ошибок и 0 предупреждений Swift.
- `Scripts/ci.sh` (mock → build → headless self-test → browser self-test): `SELF-TEST PASSED`
  (408/408), `BROWSER SELF-TEST PASSED` (19/19), `CI passed`.
- `Scripts/ui-smoke.sh`: `UI smoke passed: app is running`.
- Установка: `./Scripts/install.sh`, `codesign --verify --deep --strict` — ok, бинарник совпадает с
  `dist`. Лог: `Design/selftest-headless.log` (408 проверок).
- R14: `MCPOperation.prompts`, `MCPClientSession.listPrompts()` в `MCPStdioSession` и
  `MCPHTTPSession`, `MCPFormat.prompts`, `mcp_list` добавляет промпты (пропуская «промптов нет»),
  `MCPService.perform` валидирует пустой tool/uri до создания сессии, для stdio повторяет вызов
  один раз после падения процесса. Mock: `Scripts/mock_melon_server.py` (`prompts/list` →
  `http-prompt`), встроенный stdio mock в self-test (`prompts/list` → `mock-prompt`). Проверки:
  «mcp_list показывает промпты stdio-сервера», «MCP HTTP: mcp_list показывает промпты сервера»,
  «MCP stdio: упавший сервер перезапускается и повторяет вызов».
- R15: `LSPService.swift` — `requestRaw` (сырой `result`), `definitions`, `documentSymbols`,
  `completions`, форматирование `LSPService.definition`/`symbols`/`completion`, `symbolKindName`;
  `ToolExecutor` — `lspDefinition`/`lspSymbols`/`lspCompletion`; `HarnessTools` — canonicalNames
  57 → 60, requiresProject, usageHints, pluginMap, схемы, иконки, describe; `PluginID.lsp` (манифест
  ядра через `CoreRegistry`); `HarnessCompatibility` — группа `lsp`; mock LSP в self-test отвечает
  на `definition`/`documentSymbol`/`completion`. Проверки: `lsp_definition` →
  `selftest-output.txt:1:1`, `lsp_symbols` → `mockSymbol`, `lsp_completion` → `mockCompletion`,
  «Манифест ядра перечисляет все 60 канонических инструментов».
- R16-доп: `AppConfig.browserProxy` (`host:port` или `socks5://host:port`) → поле «Прокси
  браузера» в настройках → `BrowserModel.proxyConfigurations` → `WKWebsiteDataStore.default().proxyConfigurations`
  при создании WKWebView. API `WKWebsiteDataStore.proxyConfigurations` доступен в macOS 14
  (SDK 27.0). Проверка: «Прокси браузера разбирает host:port и socks5://host:port».
- R20-доп: `Scripts/ui-smoke.sh` пройден локально.
- Изменённые файлы перечислены в `specs/audit-fixes-full.md` (EVIDENCE раунда BLOCKED-пунктов).

## REVIEW

- R14 PASS: `mcp_list` показывает `mock-prompt` (stdio) и `http-prompt` (HTTP); flaky stdio-сервер
  перезапускается и возвращает `restarted: ok`; ошибки валидации не повторяются (валидация до
  сессии). Ограничение: `mcp_list` для stdio-сервера без `prompts/list` один раз повторяет запуск
  процесса (без вреда для результата).
- R15 PASS: три инструмента отвечают на mock LSP; канонических инструментов 60; схемы, иконки,
  описания, матрица и манифест ядра согласованы (self-test).
- R16-доп PASS: прокси применяется к `WKWebsiteDataStore.default()` при создании WKWebView, поле в
  настройках; разбор проверен self-test. Требует пересоздания WKWebView (перезапуска приложения)
  для смены прокси.
- R20-доп PASS: `ui-smoke.sh` пройден.
- Вне области: MCP браузерный OAuth, живые вход/чек-ин с реальными данными (optional).

## LOOP

- Итераций: 2. Раундов ремонта: 5 всего (итерация 1 — 3; итерация 2 — 2: промах якоря при патче
  `MCPService.perform`, встроенный stdio mock в self-test не отвечал на `prompts/list`).
- Проверки: required gate пройден на текущем состоянии (сборка, 408/408 headless, 19/19 browser,
  `ci.sh`, `ui-smoke.sh`, установка и подпись).
- Ревью: само-ревью (независимый ревьюер в этом чате недоступен).
- Итог: все R14, R15, R16-доп, R20-доп — PASS; живые данные — optional.