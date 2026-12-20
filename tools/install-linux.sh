#!/usr/bin/env bash
#
# Установка приложения Jatare на Linux (системная установка).
#
# Кладёт собранный бандл Flutter в /opt/jatare (владение root — это важно для
# pkexec: привилегированный helper не должен быть доступен на запись обычному
# пользователю), ставит иконку и .desktop-файл.
#
# Требуется root (sudo). Сначала соберите бандл:
#
#   tools/build-helper-linux.sh
#   flutter build linux --release
#   sudo tools/install-linux.sh
#
# Использование:
#   tools/install-linux.sh [--prefix /opt/jatare]
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PREFIX="/opt/jatare"
if [[ "${1:-}" == "--prefix" && -n "${2:-}" ]]; then
  PREFIX="$2"
fi

if [[ "$(id -u)" -ne 0 ]]; then
  echo "!! нужны права root: sudo tools/install-linux.sh" >&2
  exit 1
fi

BUNDLE="$ROOT/build/linux/x64/release/bundle"
if [[ ! -x "$BUNDLE/jatare_app" ]]; then
  echo "!! не найден собранный бандл: $BUNDLE" >&2
  echo "   Соберите: flutter build linux --release" >&2
  exit 1
fi
if [[ ! -x "$BUNDLE/jatare-helper" ]]; then
  echo "!! в бандле нет jatare-helper." >&2
  echo "   Соберите: tools/build-helper-linux.sh && flutter build linux --release" >&2
  exit 1
fi

echo "== установка в $PREFIX =="
rm -rf "$PREFIX"
mkdir -p "$PREFIX"
cp -a "$BUNDLE/." "$PREFIX/"
chown -R root:root "$PREFIX"
chmod 755 "$PREFIX/jatare_app" "$PREFIX/jatare-helper"

# Иконка темы.
ICON_SRC="$ROOT/linux/runner/resources/app_icon.png"
if [[ -f "$ICON_SRC" ]]; then
  install -Dm644 "$ICON_SRC" /usr/share/icons/hicolor/512x512/apps/jatare.png
  install -Dm644 "$ICON_SRC" /usr/share/icons/hicolor/256x256/apps/jatare.png
  gtk-update-icon-cache -f -t /usr/share/icons/hicolor >/dev/null 2>&1 || true
fi

# .desktop-файл.
DESKTOP_SRC="$ROOT/linux/packaging/xyz.jatare.jatare_app.desktop"
if [[ -f "$DESKTOP_SRC" ]]; then
  sed "s#^Exec=jatare_app#Exec=$PREFIX/jatare_app#" \
    "$DESKTOP_SRC" > /usr/share/applications/xyz.jatare.jatare_app.desktop
  chmod 644 /usr/share/applications/xyz.jatare.jatare_app.desktop
  update-desktop-database >/dev/null 2>&1 || true
fi

echo "== готово =="
echo "Запуск: $PREFIX/jatare_app  (или из меню приложений)"
