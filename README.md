# Melon Harness

**English** · [Русский](README.ru.md)

Melon Harness is a native desktop AI coding agent for **macOS** and **Linux**. It works inside local project folders: reads and edits files, runs commands and a live terminal, browses the web, manages git changes, delegates work to subagents and connects to MCP and LSP servers. The macOS app is written in SwiftUI / AppKit with Liquid Glass; the Linux app is an Electron implementation with the same layout, components, Frosted Glass material and SF Symbols icons.

[![Latest release](https://img.shields.io/github/v/release/vanich-git/MelonHarness?display_name=tag&sort=semver)](https://github.com/vanich-git/MelonHarness/releases/latest)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

![Melon Harness on macOS](docs/screenshots/macos-hero.jpg)

## Downloads

All installers and update manifests are published on the **[GitHub Releases page](https://github.com/vanich-git/MelonHarness/releases/latest)**.

| Platform | Architecture | Packages |
| --- | --- | --- |
| macOS 14+ | Universal (`arm64` + `x86_64`) | `MelonHarness-0.3.0.dmg` |
| Linux | `x64`, `arm64`, `armv7l` | `.AppImage`, `.tar.gz`, `.deb`, universal `.run` installer, online `-installer.sh` |
| Update manifests | — | `latest-macos.json`, `latest-linux.json` |

Every release asset also ships with a `.sha256` checksum. The `latest-macos.json` and `latest-linux.json` files are what the built-in updater reads from GitHub Releases.

### macOS

1. Download `MelonHarness-<version>.dmg` from [Releases](https://github.com/vanich-git/MelonHarness/releases/latest).
2. Open the DMG and drag **Melon Harness** into **Applications**.
3. Launch it from Applications.

The public DMG is ad-hoc signed and not notarized, so on first launch Gatekeeper may ask for confirmation. Open it via **right click → Open**, or allow it in **System Settings → Privacy & Security → Open Anyway**. Self-updates work for apps installed in `/Applications` or `~/Applications`.

### Linux

Choose the package that fits your distribution:

```bash
# AppImage (x64 example)
chmod +x MelonHarness-0.3.0-linux-x64.AppImage
./MelonHarness-0.3.0-linux-x64.AppImage

# Portable tar.gz
tar -xzf MelonHarness-0.3.0-linux-x64.tar.gz
./MelonHarness-0.3.0-linux-x64/melon-harness

# Debian / Ubuntu
sudo apt install ./MelonHarness-0.3.0-linux-x64.deb
```

Use the matching filename for `arm64` or `armv7l`. The self-contained universal installer works on any supported architecture and supports per-user or system-wide installation:

```bash
chmod +x MelonHarness-0.3.0-linux-universal-installer.run
./MelonHarness-0.3.0-linux-universal-installer.run            # per-user install
sudo ./MelonHarness-0.3.0-linux-universal-installer.run --system
./MelonHarness-0.3.0-linux-universal-installer.run --uninstall
```

Linux requires GTK3, NSS, GBM and ALSA libraries (`libgtk-3-0`, `libnss3`, `libgbm1`, `libasound2` / `libasound2t64`). The `.deb` package declares its dependencies automatically. In containers or as root, launch with `--no-sandbox`.

## Features

- **Native chat workspace** — streaming answers, a separate reasoning panel with rounds and tool calls, compact tool cards, error cards, queue, goal and plan bars, file artifacts, question cards and chat search.
- **Any OpenAI-compatible model** — Melon API models (with optional account login, bonus limits and Check In) plus custom providers with their own base URL, key, model list, context limits and reasoning effort.
- **Real project work** — file tree and editor with syntax highlighting and search, live PTY terminal, run configuration with local URL detection, git changes/diff, code review notes and document previews.
- **Browser & web** — embedded browser with page automation (navigation, snapshots, clicks, typing, scrolling, screenshots) and web fetch/search tools.
- **Extensible tool contract** — 88 canonical tools from the DeepSeek Harness 0.3.0-rc5 contract, 37 legacy aliases, toggleable plugins, MCP stdio/HTTP servers with OAuth, bundles, skills, LSP diagnostics and navigation.
- **Subagents & team work** — up to four parallel subagents with their own streamed chats in the right sidebar, follow-up messages, shared team task board and background jobs with live output.
- **Three access modes** — read-only, workspace write (default) and full access, with Plan Mode and round-level snapshots. Guarded tool paths, risk badges for destructive commands and explicit confirmation for deletes.
- **Privacy-first** — chats, settings and attachments stay on your Mac or Linux machine. There is no telemetry. API keys are stored in Keychain on macOS and in a `0600` secrets file on Linux. Only model requests, optional melon.su account calls and GitHub Releases update checks leave the device.
- **Consistent cross-platform UI** — matching layout, typography, spacing, components, popovers with pointing carets, SF Symbols icons and the same keyboard shortcuts on both platforms. The only intentional visual difference is the glass material: **Liquid Glass** on macOS, **Frosted Glass** (`backdrop-filter: blur(16px) saturate(160%)`) on Linux.

## Updates through GitHub Releases

Melon Harness updates itself from this repository's **GitHub Releases** — no separate update server is needed.

1. On launch, every hour, and from **Settings → General → Updates** (or the amber rail button), the app fetches:
   - macOS: `https://github.com/vanich-git/MelonHarness/releases/latest/download/latest-macos.json`
   - Linux: `https://github.com/vanich-git/MelonHarness/releases/latest/download/latest-linux.json`
2. The manifest is validated (schema, version ordering including pre-releases, size, SHA-256, allowed GitHub hosts) and compared with the installed version.
3. When a newer version exists, the app downloads the matching GitHub Release asset over HTTPS. Redirects are accepted only for GitHub release hosts (`github.com`, `objects.githubusercontent.com`, `release-assets.githubusercontent.com`, `github-releases.githubusercontent.com`).
4. The downloaded file is verified by size and SHA-256. On macOS the app also mounts the DMG, checks the bundle identifier and version and runs `codesign --verify --deep --strict` before replacing the app bundle and relaunching. On Linux it replaces the AppImage or unpacks the `tar.gz` with an atomic swap script, then relaunches.
5. The manifest can be signed with Ed25519 on Linux; the public key is embedded in the app. macOS checks the ad-hoc/Developer ID signature and bundled version of the downloaded app.

Release manifests are produced automatically by the release scripts (`Scripts/release.sh` on macOS and `scripts/release-linux.sh` on Linux) and uploaded together with the platform packages.

## Screenshots

### macOS

| Main window | Settings |
| --- | --- |
| ![macOS main window](docs/screenshots/macos-hero.jpg) | ![macOS settings](docs/screenshots/macos-settings.jpg) |

### Linux

| Main window | Model picker |
| --- | --- |
| ![Linux main window](docs/screenshots/linux-chat.jpg) | ![Linux model picker](docs/screenshots/linux-model-picker.jpg) |

| Settings | Access mode chooser |
| --- | --- |
| ![Linux settings](docs/screenshots/linux-settings.jpg) | ![Linux access chooser](docs/screenshots/linux-access.jpg) |

## Build from source

### macOS

Requirements: macOS 14+, Xcode 16+ (Xcode 26/27 recommended), `xcodegen` (`brew install xcodegen`).

```bash
cd "Melon Harness V2"
./Scripts/build.sh          # build universal arm64 + x86_64 app and DMG
./Scripts/ci.sh             # build + headless self-test against mock API + browser self-test
./Scripts/release.sh        # build DMG, SHA-256 and dist/release/latest-macos.json
```

The app bundle is written to `Melon Harness V2/dist/Melon Harness.app`; release files are written to `Melon Harness V2/dist/release/`.

### Linux

Requirements: Node.js 20+ and npm.

```bash
cd "Linux version"
npm ci                    # install dependencies
npm test                  # unit, renderer parity and backend tests
npm run dist:linux        # tar.gz + AppImage + deb for x64, arm64, armv7l
npm run release:linux     # packages + .sha256 + latest-linux.json + universal installer
```

Release files are written to `Linux version/dist/`. The update manifest is `latest-linux.json`; the universal installer and checksum sidecars are produced alongside the packages.

## Repository layout

```text
Melon Harness V2/     macOS app (SwiftUI / AppKit), scripts, tests and design notes
Linux version/        Linux app (Electron / JavaScript), renderer, tests and build scripts
docs/                 screenshots and release notes
.github/              CI workflow and issue templates
README.md             English documentation (this file)
README.ru.md          Russian documentation
LICENSE               MIT license
```

Application data is stored locally: `~/.config/melon-harness` on Linux and `~/Library/Application Support/MelonHarnessV2` (plus Keychain for secrets) on macOS. Project files are never uploaded anywhere by the app.

## Contributing & security

See [CONTRIBUTING.md](CONTRIBUTING.md) for build and test commands, [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) for community expectations and [SECURITY.md](SECURITY.md) for how to report vulnerabilities privately. Please do not paste API keys or tokens into public issues.

## License

[MIT](LICENSE) © 2026 vanich-git
