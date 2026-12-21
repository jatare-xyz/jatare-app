#!/usr/bin/env bash
#
# Общие функции для сборки Linux-пакетов (tools/packaging/*).
#
# Подключается через `source`. Задаёт переменные пакета, версии и функции
# сборки staging-дерева и контрольных сумм. Стиль — как у остальных tools/*.sh.
#
set -euo pipefail

# --- Корень проекта и метаданные пакета -----------------------------------

PACKAGING_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$PACKAGING_DIR/../.." && pwd)"

BINARY_NAME="jatare_app"                       # из linux/CMakeLists.txt
APP_ID="xyz.jatare.jatare_app"                 # APPLICATION_ID из CMake
PACKAGE_NAME="jatare"                          # имя пакета и команды
DISPLAY_NAME="Jatare"
GENERIC_NAME="VPN"
SUMMARY="VPN-клиент Jatare на протоколе AmneziaWG"
HOMEPAGE="https://jatare.xyz"
MAINTAINER="${MAINTAINER:-Jatare}"
MAINTAINER_EMAIL="${MAINTAINER_EMAIL:-support@jatare.xyz}"

# Лицензия (SPDX). Приложение распространяется по MIT (см. LICENSE); при
# необходимости можно переопределить: LICENSE_ID=proprietary tools/build-linux.sh ...
LICENSE_ID="${LICENSE_ID:-MIT}"

# Зависимости: GTK 3, libsecret (хранилище токена), polkit (pkexec для туннеля),
# iproute2 (helper вызывает `ip`). Для deb имена другие — см. make-deb.sh.
# Зависимости: GTK 3, libsecret (хранилище токена), polkit (pkexec для
# туннеля), iproute2 (helper вызывает `ip`), systemd (постоянный демон
# туннеля). Для deb имена другие — см. make-deb.sh. libx11/libxi нужны
# плагинам трея на рантайме (обычно уже есть).
RPM_DEPS="gtk3 libsecret polkit iproute2 systemd libX11 libXi"
PACMAN_DEPS="gtk3 libsecret polkit iproute2 systemd libx11 libxi"
DEB_DEPS="libgtk-3-0, libsecret-1-0, policykit-1, iproute2, systemd, libx11-6, libxi6"

# Каталоги установки (те же, что знает приложение и polkit-политика).
INSTALL_PREFIX="/opt/jatare"
HELPER_DIR="/usr/lib/jatare"
POLICY_DIR="/usr/share/polkit-1/actions"
SYSTEMD_UNIT_DIR="/usr/lib/systemd/system"
DESKTOP_DIR="/usr/share/applications"
METainfo_DIR="/usr/share/metainfo"
ICON_SIZES=(16 24 32 48 64 128 256 512)

BUNDLE="$ROOT/build/linux/x64/release/bundle"

# --- Версия ----------------------------------------------------------------

# Версия из pubspec.yaml (fallback, если не передали --version).
pubspec_version() {
  sed -n 's/^version:[[:space:]]*\([^+[:space:]]*\).*/\1/p' "$ROOT/pubspec.yaml" | head -1
}

pubspec_build() {
  sed -n 's/^version:[[:space:]]*[^+]*+\([0-9]*\).*/\1/p' "$ROOT/pubspec.yaml" | head -1
}

# Версия в синтаксисе конкретного формата (SPDX/дистрибутивные правила).
deb_version()   { printf '%s' "$VERSION" | sed 's/-/~/g'; }
rpm_version()   { printf '%s' "$VERSION" | sed 's/-/~/g'; }
pacman_version() { printf '%s' "$VERSION" | sed 's/-/_/g'; }

# --- Утилиты ---------------------------------------------------------------

log() { printf '  %s\n' "$*"; }
die() { printf '!! %s\n' "$*" >&2; exit 1; }

need() {
  command -v "$1" >/dev/null 2>&1 || die "не найдена утилита: $1"
}

# --- Staging: единое дерево файлов для всех форматов ------------------------
#
# Раскладывает бандл, helper, иконки, .desktop, AppStream и polkit-политику в
# staging-каталог с путями установки. Форматы упаковывают уже готовое дерево.

build_staging() {
  local staging="$1"
  rm -rf "$staging"
  mkdir -p "$staging"

  [ -x "$BUNDLE/$BINARY_NAME" ] || die "нет собранного бандла: $BUNDLE/$BINARY_NAME"

  # Приложение целиком — в /opt/jatare (root:root, не доступно на запись
  # пользователю: важно для доверия pkexec).
  mkdir -p "$staging$INSTALL_PREFIX"
  cp -a "$BUNDLE/." "$staging$INSTALL_PREFIX/"
  chmod 755 "$staging$INSTALL_PREFIX/$BINARY_NAME"

  # Helper: канонический системный путь (совпадает с аннотацией exec.path в
  # polkit-политике). В бандле он тоже есть — это резерв.
  mkdir -p "$staging$HELPER_DIR"
  cp -a "$ROOT/native/helper-linux/jatare-helper" "$staging$HELPER_DIR/jatare-helper"
  chmod 755 "$staging$HELPER_DIR/jatare-helper"

  # systemd-юнит демона туннеля (постоянный сервис от root).
  mkdir -p "$staging$SYSTEMD_UNIT_DIR"
  cp "$ROOT/native/helper-linux/jatare-helper.service" \
    "$staging$SYSTEMD_UNIT_DIR/jatare-helper.service"
  chmod 644 "$staging$SYSTEMD_UNIT_DIR/jatare-helper.service"

  # Симлинк команды в PATH.
  mkdir -p "$staging/usr/bin"
  ln -sf "$INSTALL_PREFIX/$BINARY_NAME" "$staging/usr/bin/$PACKAGE_NAME"

  # polkit-политика.
  mkdir -p "$staging$POLICY_DIR"
  cp "$ROOT/native/helper-linux/xyz.jatare.tunnel.policy" \
    "$staging$POLICY_DIR/xyz.jatare.tunnel.policy"
  chmod 644 "$staging$POLICY_DIR/xyz.jatare.tunnel.policy"

  # .desktop.
  mkdir -p "$staging$DESKTOP_DIR"
  sed "s#^Exec=.*#Exec=$INSTALL_PREFIX/$BINARY_NAME#" \
    "$PACKAGING_DIR/templates/jatare.desktop" \
    > "$staging$DESKTOP_DIR/$APP_ID.desktop"
  chmod 644 "$staging$DESKTOP_DIR/$APP_ID.desktop"

  # AppStream metainfo.
  mkdir -p "$staging$METainfo_DIR"
  # AppStream требует SPDX; для закрытой лицензии — LicenseRef-.
  local appstream_license="$LICENSE_ID"
  case "$LICENSE_ID" in
    proprietary|"custom:proprietary") appstream_license="LicenseRef-proprietary" ;;
  esac
  sed -e "s#@VERSION@#$(deb_version)#g" \
      -e "s#@LICENSE@#$appstream_license#g" \
    "$PACKAGING_DIR/templates/xyz.jatare.jatare_app.metainfo.xml" \
    > "$staging$METainfo_DIR/$APP_ID.metainfo.xml"
  chmod 644 "$staging$METainfo_DIR/$APP_ID.metainfo.xml"

  # Иконки hicolor всех размеров + масштабируемая SVG.
  local icon_svg="$ROOT/assets/brand/app_icon.svg"
  if [ -f "$icon_svg" ]; then
    local size
    for size in "${ICON_SIZES[@]}"; do
      local dir="$staging/usr/share/icons/hicolor/${size}x${size}/apps"
      mkdir -p "$dir"
      if command -v rsvg-convert >/dev/null 2>&1; then
        rsvg-convert -w "$size" -h "$size" "$icon_svg" -o "$dir/jatare.png"
      else
        # Без rsvg-convert: кладём готовый 512-растр во все каталоги.
        cp "$ROOT/linux/runner/resources/app_icon.png" "$dir/jatare.png"
      fi
      chmod 644 "$dir/jatare.png"
    done
    mkdir -p "$staging/usr/share/icons/hicolor/scalable/apps"
    cp "$icon_svg" "$staging/usr/share/icons/hicolor/scalable/apps/jatare.svg"
    chmod 644 "$staging/usr/share/icons/hicolor/scalable/apps/jatare.svg"
  else
    log "предупреждение: нет $icon_svg — иконки не установлены"
  fi

  fix_rpaths "$staging$INSTALL_PREFIX"
}

# Flutter прописывает плагинам абсолютный RPATH на временный каталог сборки
# (linux/flutter/ephemeral). Для упаковки это недопустимо: rpmbuild отклоняет
# «invalid runpath», а на другой машине путь не существует. Переписываем RPATH
# на $ORIGIN (библиотеки лежат рядом), у самого приложения — $ORIGIN/lib.
fix_rpaths() {
  local bundle="$1"
  if ! command -v patchelf >/dev/null 2>&1; then
    log "предупреждение: нет patchelf — RPATH не нормализован (rpm может упасть)"
    return
  fi
  patchelf --set-rpath '$ORIGIN/lib' "$bundle/$BINARY_NAME"
  local so
  for so in "$bundle"/lib/*.so; do
    [ -e "$so" ] || continue
    patchelf --set-rpath '$ORIGIN' "$so"
  done
}

# Контрольная сумма артефакта рядом с ним.
write_sha256() {
  local file="$1"
  ( cd "$(dirname "$file")" && sha256sum "$(basename "$file")" > "$(basename "$file").sha256" )
}

# Размер дерева в КиБ (для Installed-Size и size).
tree_size_kb() {
  du -sk "$1" | awk '{print $1}'
}
