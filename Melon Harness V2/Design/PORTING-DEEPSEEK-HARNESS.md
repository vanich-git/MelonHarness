# Как переносить обновления DeepSeek Harness в Melon Harness

Melon Harness — нативная SwiftUI/AppKit/WebKit-реализация, а не форк
TypeScript-кода DeepSeek Harness (DSH). Поэтому обновление DSH не
мержится патчем: его нужно **разобрать на пользовательские изменения и
модельный контракт**, затем реализовать нативно и проверить.

## 0. Быстрый старт: одна команда sync

Для каждого нового релиза DSH есть единая точка входа:

```bash
python3 Scripts/dsh_upstream.py sync dsh-v0.4.0-alpha.1
# или без тега — возьмёт последний релиз GitHub:
python3 Scripts/dsh_upstream.py sync
```

`sync` делает за один проход:

1. скачивает `docs/tool-catalog.md` нужного тега и сохраняет снимок в
   `Design/dsh-tool-catalog.md` (офлайн-эталон контракта);
2. вызывает `Scripts/gen_dsh_tool_schemas.py` и перегенерирует
   `MelonHarnessV2/Services/DSHToolSchemas.swift` — схемы всех инструментов,
   которых нет в ручном наборе;
3. обновляет `CFBundleShortVersionString` и `CFBundleVersion` в
   `Info.plist` из тега (`dsh-v0.3.0-rc.5` → `0.3.0-rc5`; флаг
   `--no-version` отключает шаг);
4. пишет `Design/dsh-baseline.json`: тег, версия, SHA-256 каталога, число
   инструментов, полный список имён и дату синхронизации;
5. печатает отчёт «что изменилось» (новые/исчезнувшие имена, чего нет в
   `canonicalNames`) и чек-лист переноса.

Офлайн-вариант для теста или уже скачанного каталога:

```bash
python3 Scripts/dsh_upstream.py sync dsh-v0.3.0-rc.5 \
  --catalog-file Design/dsh-tool-catalog.md
```

Проверка контракта (канонические имена против каталога + динамические
`cua_run_code`, `subagent_fork`) выполняется без сети командой:

```bash
python3 Scripts/dsh_upstream.py tools --catalog-file Design/dsh-tool-catalog.md
```

Система обновления опирается на четыре замкнутых контура: снимок каталога
(`Design/dsh-tool-catalog.md`), базовую линию (`Design/dsh-baseline.json`),
сгенерированные схемы (`DSHToolSchemas.swift`) и жёсткие проверки
self-test (число канонических имён, совпадение схем, покрытие матрицы
`HarnessCompatibility`, legacy-алиасы). Любой дрейф ловится локально до
сборки.

## 1. Зафиксировать новую версию DSH

```bash
python3 Scripts/dsh_upstream.py check
python3 Scripts/dsh_upstream.py releases --since dsh-v0.3.0-rc.5
python3 Scripts/dsh_upstream.py notes dsh-v0.4.0-alpha.1
```

- `check` показывает последний релиз DSH и сравнивает с версией из
  `MelonHarnessV2/Support/Info.plist`.
- `releases --since` перечисляет только более новые релизы.
- `notes TAG` печатает release notes выбранного тега.
- Для версии Melon Harness используется вариант DSH без префикса тега и
  без точки в `rc`: `dsh-v0.3.0-rc.5` → `0.3.0-rc5` (как сейчас в
  `Info.plist`).

## 2. Разобрать release notes по категориям

Для каждого релиза DSH выписать в отдельный файл (или сразу в
`Design/DEEPSEEK-HARNESS-<версия>-PARITY.md`) три списка:

1. **Модельный контракт** — новые/переименованные/удалённые инструменты,
   изменения параметров, описаний и поведения (например, `description`
   стал необязательным, `office_*` → `document_*`).
2. **Пользовательские функции** — новые экраны, панели, плагины, команды,
   интеграции, горячие клавиши.
3. **Исправления** — только те, что воспроизводимы в нативной архитектуре;
   Windows/Linux/React/Cordis/SDK-исправления помечать как N/A.

Внутренние изменения DSH (Cordis, React, TypeScript, SDK, plugin API)
переносить один в один не нужно: важно их **наблюдаемое поведение** для
модели и пользователя.

## 3. Сверить каталог инструментов

```bash
python3 Scripts/dsh_upstream.py tools dsh-v0.3.0-rc.5
```

Скрипт скачивает `docs/tool-catalog.md` на нужном теге DSH и сравнивает
имена с `HarnessTools.canonicalNames` в
`MelonHarnessV2/Services/ToolSchemas.swift`. Динамические инструменты DSH
(`cua_run_code`, `subagent_fork`), которых нет в заголовках каталога,
учитываются отдельным списком `DYNAMIC_TOOLS` в `Scripts/dsh_upstream.py`
и входят в эталонные 88 имён. Для каждого расхождения решить:

- **переименование** — добавить новое каноническое имя и оставить старое
  в `legacyNames` (чтобы старые чаты и self-test продолжали работать);
- **новый инструмент** — добавить схему в `ToolSchemas.swift`, обработчик
  в `ToolExecutor.swift`/`AppModel+HostTools.swift`, ветку в
  `pluginMap`, `mutatingTools`, `plugin(for:)` и тест в
  `AppModel+SelfTest.swift`;
- **удалённый/объединённый инструмент** — оставить alias и обновить
  системный промпт/описания;
- **имя совпадает, схема отличается** — привести параметры к DSH, если
  это не ломает существующие чаты, иначе зафиксировать отличие в отчёте
  паритета.

После изменений:

- обновить `HarnessTools.usageHints` и системный промпт;
- обновить `HarnessCompatibility.swift` (группы, статусы, заметки);
- обновить `CoreManifest.bundled()`/метаданные плагинов при необходимости;
- добавить проверки в self-test (количество проверок и README обновить).

## 4. Реализовать пользовательские функции

Для каждой функции:

1. Найти ближайший нативный аналог в Melon Harness (не тащить TS/React).
2. Решить: полноценная реализация, частичная (с честной пометкой в
   `Design/DEEPSEEK-HARNESS-<версия>-PARITY.md` и
   `HarnessCompatibility.swift`) или осознанный пропуск (например,
   Windows-only).
3. Соблюсти дизайн-правила приложения: стеклянная панель, тонкие рамки,
   нейтральные иконки, без лишних настроек.
4. Добавить self-test (или browser self-test для WebKit-функций) и
   проверить `Scripts/build.sh` на универсальность `arm64 + x86_64`.

## 5. Обновить версию и документацию

- `MelonHarnessV2/Support/Info.plist`: `CFBundleShortVersionString` и
  `CFBundleVersion` = версия DSH без `v`/`dsh-v` (например
  `0.3.0-rc5`); при использовании `sync` обновляется автоматически.
- `README.md`: версия, новые возможности, ограничения, ссылка на отчёт
  паритета.
- `Design/DEEPSEEK-HARNESS-<версия>-PARITY.md`: полная матрица
  «реализовано / частично / нет» по release notes и tool catalog.
- При изменении версии обновить `Scripts/release.sh` (версия берётся из
  `Info.plist` автоматически) и проверить `latest.json`.

## 6. Проверить и выпустить

```bash
# Универсальная Release-сборка ad-hoc + DMG
./Scripts/build.sh

# Self-test против mock и browser self-test
./Scripts/ci.sh

# Релизные файлы для melon.su: DMG, .sha256, latest.json
./Scripts/release.sh
```

Проверить:

- `lipo -archs "dist/Melon Harness.app/Contents/MacOS/Melon Harness"` —
  `x86_64 arm64`;
- `codesign -dv "dist/Melon Harness.app"` — `Signature=adhoc`;
- `codesign --verify --deep --strict "dist/Melon Harness.app"` — OK;
- self-test и browser self-test — 0 провалов;
- `dist/release/latest.json` содержит версию, `downloadURL`,
  `downloadSHA256` и `downloadSize` нового DMG.

Загрузить содержимое `dist/release/` в `https://melon.su/apps/melon-harness/`.
Пользователи с установленной версией увидят янтарную кнопку обновления над
настройками слева; после нажатия приложение скачает DMG, проверит SHA-256 и
подпись, перезапустится и обновится.

## Шаблон записи о переносе

```markdown
## DSH <версия> → Melon Harness <версия>

Дата:
Источник: https://github.com/deepseek-ai/deepseek-harness/releases/tag/dsh-v<тег>
Tool diff: `python3 Scripts/dsh_upstream.py tools dsh-v<тег>`

### Модельный контракт
- ...

### Реализовано
- ...

### Частично
- ...

### Нет / осознанно пропущено
- ...

### Проверка
- build: ...
- self-test: ... проверок
- browser self-test: ...
```
