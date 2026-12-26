# Melon Harness

[English](README.md) · **Русский**

Melon Harness — нативный настольный ИИ-агент для разработки под **macOS** и **Linux**. Он работает внутри локальных папок проектов: читает и редактирует файлы, запускает команды и живой терминал, открывает веб-страницы, работает с git-изменениями, делегирует задачи субагентам и подключается к MCP- и LSP-серверам. Версия для macOS написана на SwiftUI / AppKit с Liquid Glass; версия для Linux сделана на Electron с той же раскладкой, компонентами, материалом Frosted Glass и иконками SF Symbols.

[![Последний релиз](https://img.shields.io/github/v/release/vanich-git/MelonHarness?display_name=tag&sort=semver)](https://github.com/vanich-git/MelonHarness/releases/latest)
[![Лицензия: MIT](https://img.shields.io/badge/%D0%9B%D0%B8%D1%86%D0%B5%D0%BD%D0%B7%D0%B8%D1%8F-MIT-yellow.svg)](LICENSE)

![Melon Harness на macOS](docs/screenshots/macos-hero.jpg)

## Загрузка

Все установочные файлы и манифесты обновлений публикуются на **[странице GitHub Releases](https://github.com/vanich-git/MelonHarness/releases/latest)**.

| Платформа | Архитектура | Пакеты |
| --- | --- | --- |
| macOS 14+ | Универсальная (`arm64` + `x86_64`) | `MelonHarness-0.3.0.dmg` |
| Linux | `x64`, `arm64`, `armv7l` | `.AppImage`, `.tar.gz`, `.deb`, универсальный `.run`-установщик, онлайн `-installer.sh` |
| Манифесты обновлений | — | `latest-macos.json`, `latest-linux.json` |

У каждого файла релиза есть контрольная сумма `.sha256`. Именно `latest-macos.json` и `latest-linux.json` читает встроенный автообновлятор из GitHub Releases.

### macOS

1. Скачайте `MelonHarness-<версия>.dmg` со страницы [Releases](https://github.com/vanich-git/MelonHarness/releases/latest).
2. Откройте DMG и перетащите **Melon Harness** в папку **Программы**.
3. Запустите приложение из «Программ».

Публичный DMG подписан ad-hoc без нотаризации, поэтому при первом запуске Gatekeeper может попросить подтверждение. Откройте приложение через **контекстное меню → Открыть** или разрешите его в **Системные настройки → Конфиденциальность и безопасность → Всё равно открыть**. Самообновление работает для копий в `/Applications` или `~/Applications`.

### Linux

Выберите подходящий пакет:

```bash
# AppImage (пример для x64)
chmod +x MelonHarness-0.3.0-linux-x64.AppImage
./MelonHarness-0.3.0-linux-x64.AppImage

# Портативный tar.gz
tar -xzf MelonHarness-0.3.0-linux-x64.tar.gz
./MelonHarness-0.3.0-linux-x64/melon-harness

# Debian / Ubuntu
sudo apt install ./MelonHarness-0.3.0-linux-x64.deb
```

Для `arm64` и `armv7l` используйте соответствующие имена файлов. Автономный универсальный установщик работает на любой поддерживаемой архитектуре и умеет ставить приложение как для пользователя, так и в систему:

```bash
chmod +x MelonHarness-0.3.0-linux-universal-installer.run
./MelonHarness-0.3.0-linux-universal-installer.run            # установка для пользователя
sudo ./MelonHarness-0.3.0-linux-universal-installer.run --system
./MelonHarness-0.3.0-linux-universal-installer.run --uninstall
```

Для Linux нужны библиотеки GTK3, NSS, GBM и ALSA (`libgtk-3-0`, `libnss3`, `libgbm1`, `libasound2` / `libasound2t64`). Пакет `.deb` устанавливает зависимости автоматически. В контейнерах и под root запускайте с `--no-sandbox`.

## Возможности

- **Нативное рабочее пространство чата** — потоковые ответы, отдельная панель размышлений по раундам с вызовами инструментов, компактные карточки инструментов, карточки ошибок, очередь сообщений, полосы цели и плана, артефакты, карточка вопроса и поиск по чату.
- **Любая OpenAI-совместимая модель** — модели Melon API (с необязательным входом в аккаунт, бонусными лимитами и Check In) и собственные провайдеры со своим Base URL, ключом, списком моделей, лимитами контекста и уровнем reasoning effort.
- **Реальная работа с проектом** — дерево файлов и редактор с подсветкой синтаксиса и поиском, живой PTY-терминал, запуск команды с определением локального URL, git-изменения и diff, заметки Code Review и просмотр документов.
- **Браузер и веб** — встроенный браузер с автоматизацией страниц (навигация, снимки, клики, ввод, прокрутка, скриншоты) и инструменты веб-запросов и поиска.
- **Расширяемый контракт инструментов** — 88 канонических инструментов из контракта DeepSeek Harness 0.3.0-rc5, 37 legacy-алиасов, переключаемые плагины, MCP-серверы stdio/HTTP с OAuth, бандлы, навыки, диагностика и навигация LSP.
- **Субагенты и командная работа** — до четырёх параллельных субагентов со своими чатами в правой панели, дополнительные сообщения, общая доска задач и фоновые задачи с живым выводом.
- **Три режима доступа** — «Только чтение», «Запись в рабочей области» (по умолчанию) и «Полный доступ», Plan Mode и снимки режима на раунд. Ограничение путей в инструментах, бейдж риска у разрушительных команд и подтверждение удаления.
- **Приватность** — чаты, настройки и вложения остаются на вашем компьютере. Телеметрии нет. API-ключи хранятся в Keychain на macOS и в файле секретов с правами `0600` на Linux. Наружу уходят только запросы к моделям, необязательные запросы к аккаунту melon.su и проверка обновлений на GitHub Releases.
- **Единый интерфейс на обеих платформах** — одинаковая раскладка, типографика, отступы, компоненты, поповеры с язычками, иконки SF Symbols и одинаковые горячие клавиши. Единственное намеренное визуальное отличие — материал стекла: **Liquid Glass** на macOS и **Frosted Glass** (`backdrop-filter: blur(16px) saturate(160%)`) на Linux.

## Обновления через GitHub Releases

Melon Harness обновляется из **GitHub Releases** этого репозитория — отдельный сервер обновлений больше не нужен.

1. При запуске, раз в час и через **Настройки → Общие → Обновления** (или янтарную кнопку в стойке) приложение запрашивает:
   - macOS: `https://github.com/vanich-git/MelonHarness/releases/latest/download/latest-macos.json`
   - Linux: `https://github.com/vanich-git/MelonHarness/releases/latest/download/latest-linux.json`
2. Манифест проверяется (схема, сравнение версий включая pre-release, размер, SHA-256, разрешённые хосты GitHub) и сравнивается с установленной версией.
3. Если доступна новая версия, приложение скачивает нужный файл релиза по HTTPS. Редиректы разрешены только для хостов GitHub Releases (`github.com`, `objects.githubusercontent.com`, `release-assets.githubusercontent.com`, `github-releases.githubusercontent.com`).
4. Файл проверяется по размеру и SHA-256. На macOS приложение монтирует DMG, сверяет идентификатор и версию бандла и выполняет `codesign --verify --deep --strict`, затем заменяет бандл и перезапускается. На Linux оно заменяет AppImage или распаковывает `tar.gz` атомарным swap-скриптом и перезапускает приложение.
5. Манифест для Linux может быть подписан Ed25519; публичный ключ встроен в приложение. macOS проверяет подпись и версию загруженного приложения.

Манифесты создаются релизными скриптами (`Scripts/release.sh` для macOS и `scripts/release-linux.sh` для Linux) и загружаются вместе с пакетами платформ.

## Скриншоты

### macOS

| Главное окно | Настройки |
| --- | --- |
| ![Главное окно macOS](docs/screenshots/macos-hero.jpg) | ![Настройки macOS](docs/screenshots/macos-settings.jpg) |

### Linux

| Главное окно | Выбор модели |
| --- | --- |
| ![Главное окно Linux](docs/screenshots/linux-chat.jpg) | ![Выбор модели Linux](docs/screenshots/linux-model-picker.jpg) |

| Настройки | Выбор прав агента |
| --- | --- |
| ![Настройки Linux](docs/screenshots/linux-settings.jpg) | ![Права агента Linux](docs/screenshots/linux-access.jpg) |

## Сборка из исходников

### macOS

Нужны macOS 14+, Xcode 16+ (рекомендуется Xcode 26/27), `xcodegen` (`brew install xcodegen`).

```bash
cd "Melon Harness V2"
./Scripts/build.sh          # сборка универсального arm64 + x86_64 приложения и DMG
./Scripts/ci.sh             # сборка + headless self-test против mock API + browser self-test
./Scripts/release.sh        # DMG, SHA-256 и dist/release/latest-macos.json
```

Приложение появится в `Melon Harness V2/dist/Melon Harness.app`, релизные файлы — в `Melon Harness V2/dist/release/`.

### Linux

Нужны Node.js 20+ и npm.

```bash
cd "Linux version"
npm ci                    # установка зависимостей
npm test                  # юнит-тесты, тесты паритета renderer и backend
npm run dist:linux        # tar.gz + AppImage + deb для x64, arm64, armv7l
npm run release:linux     # пакеты + .sha256 + latest-linux.json + универсальный установщик
```

Релизные файлы появятся в `Linux version/dist/`. Манифест обновления называется `latest-linux.json`; рядом создаются универсальный установщик и контрольные суммы `.sha256`.

## Структура репозитория

```text
Melon Harness V2/     приложение macOS (SwiftUI / AppKit), скрипты, тесты и заметки
Linux version/        приложение Linux (Electron / JavaScript), renderer, тесты и скрипты сборки
docs/                 скриншоты и заметки к релизам
.github/              CI и шаблоны issue
README.md             документация на английском
README.ru.md          эта документация
LICENSE               лицензия MIT
```

Данные приложения хранятся локально: `~/.config/melon-harness` в Linux и `~/Library/Application Support/MelonHarnessV2` (плюс Keychain для секретов) в macOS. Файлы проектов приложение никуда не загружает.

## Участие и безопасность

Команды сборки и тестов описаны в [CONTRIBUTING.md](CONTRIBUTING.md), правила общения — в [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md), порядок сообщения об уязвимостях — в [SECURITY.md](SECURITY.md). Пожалуйста, не публикуйте API-ключи и токены в открытых issue.

## Лицензия

[MIT](LICENSE) © 2026 vanich-git
