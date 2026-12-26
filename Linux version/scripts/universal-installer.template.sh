#!/bin/sh
# Melon Harness universal Linux installer (per-user or system-wide).
# One script for all supported Linux architectures: x64, arm64, armv7l.
# Installs the portable tar.gz bundle without FUSE, root, or a specific
# distribution's package manager, creates a CLI launcher and a desktop entry.
set -eu

MELON_VERSION="@@VERSION@@"
MELON_BASE_URL="@@BASE_URL@@"
MELON_EMBEDDED="@@EMBEDDED@@"
MELON_PAYLOAD_LINE="@@PAYLOAD_LINE@@"
MELON_SHA_X64="@@SHA_X64@@"
MELON_SHA_ARM64="@@SHA_ARM64@@"
MELON_SHA_ARMV7L="@@SHA_ARMV7L@@"
MELON_SIZE_X64="@@SIZE_X64@@"
MELON_SIZE_ARM64="@@SIZE_ARM64@@"
MELON_SIZE_ARMV7L="@@SIZE_ARMV7L@@"

MODE="user"
TARGET_DIR=""
DESKTOP=1
LINK=1
DRY_RUN=0
CHECK_ONLY=0
UNINSTALL=0
PURGE=0
FORCE_ARCH=""
FROM_FILE=""

usage() {
  cat <<USAGE
Melon Harness $MELON_VERSION — универсальный установщик для Linux

Использование:
  $(basename "$0") [параметры]

Параметры:
  --user               Установить для текущего пользователя (по умолчанию:
                       \${XDG_DATA_HOME:-\$HOME/.local/share}/melon-harness)
  --system             Установить для всех пользователей (/opt/melon-harness;
                       нужны права root: sudo)
  --dir <путь>         Свой каталог установки приложения
  --no-desktop         Не создавать ярлык в меню приложений
  --no-link            Не создавать команду в PATH (melon-harness)
  --from-file <файл>   Установить из локального
                       MelonHarness-$MELON_VERSION-linux-<arch>.tar.gz
  --arch <арх>         Архитектура: x64, arm64 или armv7l (по умолчанию
                       определяется через uname -m)
  --dry-run            Показать действия без изменений в системе
  --check              Проверить окружение и зависимости, ничего не менять
  --uninstall          Удалить приложение, ярлык и команду (данные сохраняются)
  --purge              Вместе с --uninstall удалить данные приложения
                       (~/.config/melon-harness)
  --version            Показать версию установщика
  --help               Показать эту справку

Установщик работает в Debian/Ubuntu, Fedora/RHEL/Rocky/Alma, openSUSE,
Arch/Manjaro и других glibc-дистрибутивах Linux. Для Alpine (musl) нужен
пакет glibc; AppImage/FUSE и root для пользовательской установки не нужны.
USAGE
}

die() {
  printf 'Ошибка: %s\n' "$*" >&2
  exit 1
}

info() {
  printf '==> %s\n' "$*"
}

warn() {
  printf 'Внимание: %s\n' "$*" >&2
}

need_arg() {
  [ "$#" -ge 2 ] || die "для $1 нужно значение"
}

parse_args() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --user) MODE="user"; shift ;;
      --system) MODE="system"; shift ;;
      --dir) need_arg "$@"; TARGET_DIR="$2"; shift 2 ;;
      --dir=*) TARGET_DIR="${1#--dir=}"; shift ;;
      --no-desktop) DESKTOP=0; shift ;;
      --no-link) LINK=0; shift ;;
      --from-file) need_arg "$@"; FROM_FILE="$2"; shift 2 ;;
      --from-file=*) FROM_FILE="${1#--from-file=}"; shift ;;
      --arch) need_arg "$@"; FORCE_ARCH="$2"; shift 2 ;;
      --arch=*) FORCE_ARCH="${1#--arch=}"; shift ;;
      --dry-run) DRY_RUN=1; shift ;;
      --check) CHECK_ONLY=1; shift ;;
      --uninstall) UNINSTALL=1; shift ;;
      --purge) PURGE=1; shift ;;
      --version) printf 'Melon Harness universal installer %s\n' "$MELON_VERSION"; exit 0 ;;
      --help|-h) usage; exit 0 ;;
      --) shift; break ;;
      *) die "неизвестный параметр: $1 (см. --help)" ;;
    esac
  done
  [ "$#" -eq 0 ] || die "лишние аргументы: $*"
  if [ "$UNINSTALL" -eq 1 ] && [ "$CHECK_ONLY" -eq 1 ]; then
    die "--check и --uninstall нельзя сочетать"
  fi
  if [ "$MODE" = "system" ] && [ -n "$TARGET_DIR" ]; then
    die "--system и --dir нельзя сочетать"
  fi
}

check_platform() {
  os_name="$(uname -s 2>/dev/null || echo unknown)"
  if [ "$os_name" != "Linux" ] && [ "${MELON_INSTALLER_ALLOW_NON_LINUX:-0}" != "1" ]; then
    die "установщик предназначен для Linux (обнаружено: $os_name)"
  fi
  if [ "$(id -u 2>/dev/null || echo 1)" -ne 0 ] && [ "$MODE" = "system" ] && [ "$DRY_RUN" -eq 0 ] && [ "$CHECK_ONLY" -eq 0 ]; then
    die "для --system нужны права root: запустите через sudo"
  fi
}

detect_arch() {
  if [ -n "$FORCE_ARCH" ]; then
    case "$FORCE_ARCH" in
      x64|amd64|x86_64|arm64|aarch64|armv7l|armv7|armhf) ;;
      *) die "неподдерживаемая архитектура: $FORCE_ARCH (доступны x64, arm64, armv7l)" ;;
    esac
  else
    machine="$(uname -m 2>/dev/null || echo unknown)"
    case "$machine" in
      x86_64|amd64) FORCE_ARCH="x64" ;;
      aarch64|arm64) FORCE_ARCH="arm64" ;;
      armv7l|armv7|armhf) FORCE_ARCH="armv7l" ;;
      *) die "архитектура $machine не поддерживается (доступны x64, arm64, armv7l; Electron 42 не поддерживает ia32)" ;;
    esac
  fi
  case "$FORCE_ARCH" in
    x64|amd64|x86_64) ARCH="x64"; EXPECTED_SHA="$MELON_SHA_X64"; EXPECTED_SIZE="$MELON_SIZE_X64" ;;
    arm64|aarch64) ARCH="arm64"; EXPECTED_SHA="$MELON_SHA_ARM64"; EXPECTED_SIZE="$MELON_SIZE_ARM64" ;;
    armv7l|armv7|armhf) ARCH="armv7l"; EXPECTED_SHA="$MELON_SHA_ARMV7L"; EXPECTED_SIZE="$MELON_SIZE_ARMV7L" ;;
  esac
  ARCHIVE_NAME="MelonHarness-$MELON_VERSION-linux-$ARCH.tar.gz"
}

resolve_paths() {
  if [ -z "$TARGET_DIR" ]; then
    if [ "$MODE" = "system" ]; then
      TARGET_DIR="/opt/melon-harness"
    else
      data_home="${XDG_DATA_HOME:-$HOME/.local/share}"
      TARGET_DIR="$data_home/melon-harness"
    fi
  else
    case "$TARGET_DIR" in
      /*) ;;
      *) TARGET_DIR="$(pwd)/$TARGET_DIR" ;;
    esac
  fi
  [ "$TARGET_DIR" != "/" ] || die "каталог установки не может быть /"
  if [ "$MODE" = "system" ]; then
    BIN_PATH="/usr/local/bin/melon-harness"
    DESKTOP_PATH="/usr/share/applications/melon-harness.desktop"
    ICON_PATH="/usr/share/icons/hicolor/512x512/apps/melon-harness.png"
  else
    BIN_PATH="$HOME/.local/bin/melon-harness"
    DESKTOP_PATH="${XDG_DATA_HOME:-$HOME/.local/share}/applications/melon-harness.desktop"
    ICON_PATH="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/512x512/apps/melon-harness.png"
  fi
}

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif command -v openssl >/dev/null 2>&1; then
    openssl dgst -sha256 "$1" | awk '{print $NF}'
  else
    return 127
  fi
}

file_size_of() {
  wc -c < "$1" | tr -d ' '
}

install_glibc_packages() {
  pm="$1"
  case "$pm" in
    apt) printf '  sudo apt update && sudo apt install -y libgtk-3-0 libnss3 libgbm1 libasound2t64 libxss1 libxtst6 libatk-bridge2.0-0 libcups2 libdrm2 libxcomposite1 libxdamage1 libxfixes3 libxrandr2 libpango-1.0-0 libcairo2 libatspi2.0-0 libx11-xcb1 libxkbcommon0 libsecret-1-0' ;;
    dnf|yum) printf '  sudo %s install -y gtk3 nss mesa-libgbm alsa-lib libXScrnSaver libXtst at-spi2-atk cups-libs libdrm libXcomposite libXdamage libXfixes libXrandr pango cairo libxcb libxkbcommon libsecret' "$pm" ;;
    pacman) printf '  sudo pacman -S --needed gtk3 nss mesa alsa-lib libxss libxtst at-spi2-atk cups libdrm libxcomposite libxdamage libxfixes libxrandr pango cairo libxcb libxkbcommon libsecret' ;;
    zypper) printf '  sudo zypper install gtk3 mozilla-nss libgbm1 libasound2 libXss1 libXtst6 at-spi2-atk libcups2 libdrm2 libXcomposite1 libXdamage1 libXfixes3 libXrandr2 libpango-1_0-0 cairo libxcb1 libxkbcommon0 libsecret-1-0' ;;
    apk) printf '  sudo apk add gtk+3.0 nss mesa-gbm alsa-lib libxscrnsaver libxtst at-spi2-atk cups-libs libdrm libxcomposite libxdamage libxfixes libxrandr pango cairo libxcb libxkbcommon libsecret' ;;
    *) printf '  установите библиотеки GTK3, NSS, GBM, ALSA, XSS, Xtst, AT-SPI2, CUPS, DRM, XComposite, XDamage, XFixes, XRandR, Pango, Cairo, XCB, XKBCommon, libsecret' ;;
  esac
}

detect_package_manager() {
  for pm in apt dnf yum pacman zypper apk; do
    if command -v "$pm" >/dev/null 2>&1; then
      printf '%s' "$pm"
      return 0
    fi
  done
  printf 'unknown'
}

check_dependencies() {
  missing=""
  if command -v ldconfig >/dev/null 2>&1; then
    libs="$(ldconfig -p 2>/dev/null || true)"
    for lib in libgtk-3.so.0 libnss3.so libgbm.so.1 libasound.so.2 libXss.so.1 libXtst.so.6 libatk-bridge-2.0.so.0 libcups.so.2 libdrm.so.2 libXcomposite.so.1 libXdamage.so.1 libXfixes.so.3 libXrandr.so.2 libpango-1.0.so.0 libcairo.so.2 libatspi.so.0 libX11-xcb.so.1 libxkbcommon.so.0 libsecret-1.so.0; do
      case "$libs" in
        *"$lib"*) ;;
        *) missing="$missing $lib" ;;
      esac
    done
  else
    warn "ldconfig не найден — не могу проверить библиотеки Electron"
    return 2
  fi
  if [ -n "$missing" ]; then
    pm="$(detect_package_manager)"
    warn "не найдены библиотеки Electron:$missing"
    printf 'Установите их пакетным менеджером:\n'
    install_glibc_packages "$pm"
    printf '\n'
    return 1
  fi
  return 0
}

check_commands() {
  missing_cmd=""
  for cmd in tar mkdir cp rm mv ln chmod cat awk wc tr sed uname id; do
    command -v "$cmd" >/dev/null 2>&1 || missing_cmd="$missing_cmd $cmd"
  done
  [ -z "$missing_cmd" ] || die "не найдены обязательные команды:$missing_cmd"
  if [ "$EMBEDDED" != "1" ] && [ -z "$FROM_FILE" ]; then
    if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
      die "нужен curl или wget для загрузки архива (или используйте --from-file)"
    fi
  fi
}

show_environment() {
  printf 'Melon Harness — проверка окружения\n'
  printf '  Версия: %s\n' "$MELON_VERSION"
  printf '  ОС: %s\n' "$(uname -s 2>/dev/null || echo unknown)"
  printf '  Ядро: %s\n' "$(uname -r 2>/dev/null || echo unknown)"
  printf '  Архитектура: %s (%s)\n' "$ARCH" "$(uname -m 2>/dev/null || echo unknown)"
  if command -v ldd >/dev/null 2>&1; then
    printf '  libc: %s\n' "$(ldd --version 2>&1 | head -n 1 || true)"
  fi
  printf '  Каталог установки: %s\n' "$TARGET_DIR"
  printf '  Команда: %s\n' "$([ "$LINK" -eq 1 ] && printf '%s' "$BIN_PATH" || printf 'не создаётся')"
  printf '  Ярлык: %s\n' "$([ "$DESKTOP" -eq 1 ] && printf '%s' "$DESKTOP_PATH" || printf 'не создаётся')"
  dep_rc=0
  check_dependencies || dep_rc=$?
  if [ "$dep_rc" -eq 0 ]; then
    printf '  Библиотеки Electron: найдены\n'
  elif [ "$dep_rc" -eq 2 ]; then
    printf '  Библиотеки Electron: проверить не удалось\n'
  else
    printf '  Библиотеки Electron: есть отсутствующие (см. выше)\n'
  fi
}

download_file() {
  url="$1"
  dest="$2"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --retry 3 --connect-timeout 20 -o "$dest" "$url" || return 1
  elif command -v wget >/dev/null 2>&1; then
    wget -q --tries=3 --timeout=20 -O "$dest" "$url" || return 1
  else
    return 1
  fi
}

make_executable() {
  chmod 755 "$1"
}

desktop_quote() {
  escaped="$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g; s/`/\\`/g; s/\$/\\$/g')"
  printf '"%s"' "$escaped"
}

write_launcher() {
  wrapper_path="$1"
  app_bin="$2"
  mkdir -p "$(dirname "$wrapper_path")"
  {
    printf '#!/bin/sh\n'
    printf '# Melon Harness launcher\n'
    printf 'exec %s "$@"\n' "$(printf '%s' "$app_bin" | sed "s/'/'\\\\''/g; s/^/'/; s/$/'/")"
  } > "$wrapper_path"
  make_executable "$wrapper_path"
}

read_install_info() {
  INFO_FILE="$1/.melon-install"
  INSTALLED_VERSION="$MELON_VERSION"
  INSTALLED_ARCH="$ARCH"
  INSTALLED_MODE="$MODE"
  INSTALLED_BIN="$BIN_PATH"
  INSTALLED_DESKTOP="$DESKTOP_PATH"
  INSTALLED_ICON="$ICON_PATH"
  if [ -f "$INFO_FILE" ]; then
    while IFS='=' read -r key value; do
      case "$key" in
        VERSION) INSTALLED_VERSION="$value" ;;
        ARCH) INSTALLED_ARCH="$value" ;;
        MODE) INSTALLED_MODE="$value" ;;
        BIN_PATH) INSTALLED_BIN="$value" ;;
        DESKTOP_PATH) INSTALLED_DESKTOP="$value" ;;
        ICON_PATH) INSTALLED_ICON="$value" ;;
      esac
    done < "$INFO_FILE"
  fi
}

write_install_info() {
  {
    printf 'VERSION=%s\n' "$MELON_VERSION"
    printf 'ARCH=%s\n' "$ARCH"
    printf 'MODE=%s\n' "$MODE"
    printf 'INSTALL_DIR=%s\n' "$TARGET_DIR"
    printf 'BIN_PATH=%s\n' "$BIN_PATH"
    printf 'DESKTOP_PATH=%s\n' "$DESKTOP_PATH"
    printf 'ICON_PATH=%s\n' "$ICON_PATH"
    printf 'DESKTOP_ENABLED=%s\n' "$DESKTOP"
    printf 'LINK_ENABLED=%s\n' "$LINK"
  } > "$TARGET_DIR/.melon-install"
  chmod 644 "$TARGET_DIR/.melon-install" 2>/dev/null || true
}

run_desktop_refresh() {
  if [ -n "${INSTALLED_DESKTOP:-}" ] && command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$(dirname "$INSTALLED_DESKTOP")" >/dev/null 2>&1 || true
  fi
  if [ -n "${INSTALLED_ICON:-}" ] && command -v gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t "$(dirname "$(dirname "$(dirname "$INSTALLED_ICON")")")" >/dev/null 2>&1 || true
  fi
}

do_uninstall() {
  read_install_info "$TARGET_DIR"
  if [ "$UNINSTALL" -eq 1 ] && [ "$INSTALLED_MODE" = "system" ] && [ "$MODE" != "system" ] && [ "$(id -u 2>/dev/null || echo 1)" -ne 0 ]; then
    die "системная установка: для удаления запустите через sudo"
  fi
  if [ "$DRY_RUN" -eq 1 ]; then
    info "будет удалено:"
    printf '  приложение: %s\n' "$TARGET_DIR"
    [ -n "$INSTALLED_BIN" ] && printf '  команда: %s\n' "$INSTALLED_BIN"
    [ -n "$INSTALLED_DESKTOP" ] && printf '  ярлык: %s\n' "$INSTALLED_DESKTOP"
    [ -n "$INSTALLED_ICON" ] && printf '  иконка: %s\n' "$INSTALLED_ICON"
    [ "$PURGE" -eq 1 ] && printf '  данные: %s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/melon-harness"
    return 0
  fi
  if [ ! -d "$TARGET_DIR" ] && [ ! -e "$INSTALLED_BIN" ] && [ ! -e "$INSTALLED_DESKTOP" ]; then
    warn "установка Melon Harness не найдена (${TARGET_DIR})"
    return 0
  fi
  if [ -n "$INSTALLED_BIN" ] && [ -f "$INSTALLED_BIN" ]; then
    if grep -q '# Melon Harness launcher' "$INSTALLED_BIN" 2>/dev/null; then
      rm -f "$INSTALLED_BIN"
    fi
  fi
  if [ -n "$INSTALLED_DESKTOP" ] && [ -f "$INSTALLED_DESKTOP" ]; then
    rm -f "$INSTALLED_DESKTOP"
  fi
  if [ -n "$INSTALLED_ICON" ] && [ -f "$INSTALLED_ICON" ]; then
    rm -f "$INSTALLED_ICON"
  fi
  if [ -d "$TARGET_DIR" ]; then
    rm -rf "$TARGET_DIR"
  fi
  if [ "$PURGE" -eq 1 ]; then
    rm -rf "${XDG_CONFIG_HOME:-$HOME/.config}/melon-harness"
  fi
  run_desktop_refresh
  info "Melon Harness удалён из ${TARGET_DIR}."
  if [ "$PURGE" -eq 1 ]; then
    info "Данные приложения удалены."
  else
    info "Данные приложения сохранены в ${XDG_CONFIG_HOME:-$HOME/.config}/melon-harness"
  fi
}

verify_archive() {
  archive="$1"
  expected="$2"
  expected_size="$3"
  actual_size="$(file_size_of "$archive")"
  if [ -n "$expected_size" ] && [ "$expected_size" != "0" ] && [ "$actual_size" != "$expected_size" ]; then
    die "размер архива не совпал: ожидался $expected_size байт, получен $actual_size"
  fi
  actual_sha="$(sha256_of "$archive")" || die "не удалось вычислить SHA-256 (нужен sha256sum, shasum или openssl)"
  [ -n "$expected" ] || return 0
  if [ "$actual_sha" != "$expected" ]; then
    die "SHA-256 архива не совпал: ожидался $expected, получен $actual_sha"
  fi
}

prepare_archive() {
  work_dir="$1"
  archive="$work_dir/$ARCHIVE_NAME"
  if [ -n "$FROM_FILE" ]; then
    [ -f "$FROM_FILE" ] || die "файл не найден: $FROM_FILE"
    info "использую локальный архив: $FROM_FILE"
    cp "$FROM_FILE" "$archive"
  elif [ "$EMBEDDED" = "1" ]; then
    [ -r "$0" ] || die "встроенный установщик нужно запускать как файл: ./$(basename "$0")"
    info "распаковываю встроенный архив для $ARCH..."
    tail -n +"$MELON_PAYLOAD_LINE" "$0" | tar -xzf - -C "$work_dir" "$ARCHIVE_NAME" || die "не удалось извлечь встроенный архив"
    [ -f "$archive" ] || die "во встроенном payload нет $ARCHIVE_NAME"
  else
    url="$MELON_BASE_URL/$ARCHIVE_NAME"
    info "скачиваю $url ..."
    download_file "$url" "$archive" || die "не удалось скачать $url"
  fi
  verify_archive "$archive" "$EXPECTED_SHA" "$EXPECTED_SIZE"
  ARCHIVE_PATH="$archive"
}

install_from_archive() {
  archive="$1"
  verify_archive "$archive" "$EXPECTED_SHA" "$EXPECTED_SIZE"
  work="$2"
  mkdir -p "$work/extract"
  info "распаковываю $ARCHIVE_NAME ..."
  tar -xzf "$archive" -C "$work/extract" || die "не удалось распаковать архив"
  app_root=""
  for candidate in "$work/extract"/*; do
    if [ -d "$candidate" ] && [ -x "$candidate/melon-harness" ]; then
      app_root="$candidate"
      break
    fi
  done
  [ -n "$app_root" ] || die "в архиве не найден исполняемый файл melon-harness"

  parent_dir="$(dirname "$TARGET_DIR")"
  mkdir -p "$parent_dir" 2>/dev/null || die "не удалось создать каталог $parent_dir (нужны права?)"
  staged="$TARGET_DIR.new.$$"
  backup="$TARGET_DIR.old.$$"
  rm -rf "$staged" "$backup"
  if [ "$DRY_RUN" -eq 1 ]; then
    info "будет установлено: $TARGET_DIR (архитектура $ARCH, версия $MELON_VERSION)"
    return 0
  fi
  mv "$app_root" "$staged" || die "не удалось подготовить каталог установки"
  if [ "$MODE" = "system" ] && [ "$(id -u 2>/dev/null || echo 1)" -eq 0 ] && [ -f "$staged/chrome-sandbox" ]; then
    chown root:root "$staged/chrome-sandbox" 2>/dev/null || true
    chmod 4755 "$staged/chrome-sandbox" 2>/dev/null || true
  fi
  if [ -e "$TARGET_DIR" ]; then
    mv "$TARGET_DIR" "$backup" || { rm -rf "$staged"; die "не удалось заменить старую установку"; }
  fi
  if ! mv "$staged" "$TARGET_DIR"; then
    if [ -e "$backup" ]; then mv "$backup" "$TARGET_DIR" || true; fi
    die "не удалось установить приложение в $TARGET_DIR"
  fi
  write_launcher "$TARGET_DIR/melon-harness-launcher" "$TARGET_DIR/melon-harness"

  if [ "$LINK" -eq 1 ]; then
    mkdir -p "$(dirname "$BIN_PATH")" 2>/dev/null || true
    write_launcher "$BIN_PATH" "$TARGET_DIR/melon-harness" || die "не удалось создать $BIN_PATH"
  fi

  if [ "$DESKTOP" -eq 1 ]; then
    if [ -f "$TARGET_DIR/resources/app/assets/icon.png" ]; then
      mkdir -p "$(dirname "$ICON_PATH")"
      cp "$TARGET_DIR/resources/app/assets/icon.png" "$ICON_PATH" || true
    fi
    mkdir -p "$(dirname "$DESKTOP_PATH")"
    exec_path="$TARGET_DIR/melon-harness"
    if [ "$LINK" -eq 1 ] && [ -x "$BIN_PATH" ]; then exec_path="$BIN_PATH"; fi
    exec_quoted="$(desktop_quote "$exec_path")"
    {
      printf '[Desktop Entry]\n'
      printf 'Type=Application\n'
      printf 'Version=1.0\n'
      printf 'Name=Melon Harness\n'
      printf 'Comment=AI coding agent with local tools and MCP\n'
      printf 'Exec=%s %%U\n' "$exec_quoted"
      printf 'Icon=%s\n' "$ICON_PATH"
      printf 'Terminal=false\n'
      printf 'Categories=Development;Utility;\n'
      printf 'StartupNotify=true\n'
      printf 'StartupWMClass=melon-harness\n'
    } > "$DESKTOP_PATH"
    chmod 644 "$DESKTOP_PATH" 2>/dev/null || true
    run_desktop_refresh
  fi

  write_install_info
  rm -rf "$backup" 2>/dev/null || true
  info "Melon Harness $MELON_VERSION ($ARCH) установлен в $TARGET_DIR"
  if [ "$LINK" -eq 1 ]; then info "команда: $BIN_PATH"; fi
  if [ "$DESKTOP" -eq 1 ]; then info "ярлык: $DESKTOP_PATH"; fi
  case ":$PATH:" in
    *":$(dirname "$BIN_PATH"):"*) ;;
    *) if [ "$LINK" -eq 1 ]; then warn "каталог $(dirname "$BIN_PATH") отсутствует в PATH — добавьте его или запускайте $TARGET_DIR/melon-harness"; fi ;;
  esac
  if [ "$MODE" = "user" ] && [ "$DRY_RUN" -eq 0 ]; then
    if command -v xdg-desktop-menu >/dev/null 2>&1 && [ "$DESKTOP" -eq 1 ]; then :; fi
  fi
}

main() {
  parse_args "$@"
  check_platform
  detect_arch
  resolve_paths
  INSTALLED_VERSION="$MELON_VERSION"
  INSTALLED_ARCH="$ARCH"
  INSTALLED_MODE="$MODE"
  INSTALLED_BIN=""
  INSTALLED_DESKTOP=""
  INSTALLED_ICON=""
  ARCHIVE_PATH=""
  EMBEDDED="$MELON_EMBEDDED"
  if [ "$EMBEDDED" != "1" ]; then EMBEDDED=0; fi
  check_commands
  if [ "$CHECK_ONLY" -eq 1 ]; then
    show_environment
    exit 0
  fi
  if [ "$UNINSTALL" -eq 1 ]; then
    do_uninstall
    exit 0
  fi
  if [ "$DRY_RUN" -eq 1 ]; then
    show_environment
    info "архив: $ARCHIVE_NAME"
    if [ -n "$FROM_FILE" ]; then info "локальный файл: $FROM_FILE"; elif [ "$EMBEDDED" = "1" ]; then info "источник: встроенный payload"; else info "URL: $MELON_BASE_URL/$ARCHIVE_NAME"; fi
  fi
  tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/melon-install.XXXXXX")" || die "не удалось создать временный каталог"
  cleanup() { rm -rf "$tmp_dir" 2>/dev/null || true; }
  trap cleanup EXIT INT TERM HUP
  archive=""
  if [ "$DRY_RUN" -eq 0 ]; then
    prepare_archive "$tmp_dir"
    archive="$ARCHIVE_PATH"
  else
    if [ -n "$FROM_FILE" ] && [ -f "$FROM_FILE" ]; then verify_archive "$FROM_FILE" "$EXPECTED_SHA" "$EXPECTED_SIZE" || true; fi
  fi
  if [ "$DRY_RUN" -eq 1 ]; then
    info "будет установлено: $TARGET_DIR (архитектура $ARCH, версия $MELON_VERSION)"
    exit 0
  fi
  install_from_archive "$archive" "$tmp_dir"
  exit 0
}

main "$@"
exit 0
