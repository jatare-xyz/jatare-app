#!/usr/bin/env bash
#
# Сборка .AppImage из готового staging-дерева.
#
# Требуется appimagetool (скачивается в кэш tools/packaging/.cache, если нет в
# PATH). GTK не бандлим — см. templates/appimage/AppRun.
#
# Использование:
#   VERSION=0.2.0 BUILD=1 STAGING=/path DIST=/path tools/packaging/make-appimage.sh
#
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=common.sh
source "$HERE/common.sh"

: "${VERSION:?VERSION не задан}"
: "${BUILD:=1}"
: "${STAGING:?STAGING не задан}"
: "${DIST:?DIST не задан}"

APPIMAGETOOL="${APPIMAGETOOL:-$(command -v appimagetool || true)}"
CACHE="$PACKAGING_DIR/.cache"
if [ -z "$APPIMAGETOOL" ]; then
  APPIMAGETOOL="$CACHE/appimagetool-x86_64.AppImage"
  if [ ! -x "$APPIMAGETOOL" ]; then
    need curl
    mkdir -p "$CACHE"
    echo "== загрузка appimagetool =="
    curl -fL --retry 3 \
      -o "$APPIMAGETOOL" \
      "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage"
    chmod +x "$APPIMAGETOOL"
  fi
fi

# Рантайм AppImage (type2-runtime) скачиваем сами и передаём через
# --runtime-file: иначе appimagetool тянет его в момент сборки, и при сбое сети
# сборка падает. Можно задать готовый файл через APPIMAGE_RUNTIME_FILE.
RUNTIME="${APPIMAGE_RUNTIME_FILE:-$CACHE/runtime-x86_64}"
if [ ! -s "$RUNTIME" ]; then
  need curl
  mkdir -p "$CACHE"
  echo "== загрузка рантайма AppImage =="
  curl -fL --retry 3 \
    -o "$RUNTIME" \
    "https://github.com/AppImage/type2-runtime/releases/download/continuous/runtime-x86_64"
fi

OUT="$DIST/Jatare-${VERSION}-x86_64.AppImage"

# AppDir. Бандл Flutter кладём в usr/bin целиком: движок ищет lib/ и data/
# рядом с исполняемым файлом (Platform.resolvedExecutable).
APPDIR="$DIST/.AppDir"
rm -rf "$APPDIR"
mkdir -p "$APPDIR/usr/bin"
cp -a "$STAGING$INSTALL_PREFIX/." "$APPDIR/usr/bin/"

# Helper туннеля — рядом с приложением: при первом запуске приложение ставит
# его в /usr/lib/jatare через pkexec (внутри AppImage путь временный).
cp -a "$ROOT/native/helper-linux/jatare-helper" "$APPDIR/usr/bin/jatare-helper"
chmod 755 "$APPDIR/usr/bin/jatare-helper" "$APPDIR/usr/bin/$BINARY_NAME"

# .desktop и иконка — в корень AppDir (требование appimagetool). В AppImage
# Exec указывает на бинарь внутри образа, а не на системный путь.
sed 's#^Exec=.*#Exec=jatare_app#' \
  "$STAGING$DESKTOP_DIR/$APP_ID.desktop" > "$APPDIR/$APP_ID.desktop"
ICON_SRC="$ROOT/linux/runner/resources/app_icon.png"
cp "$ICON_SRC" "$APPDIR/jatare.png"
cp "$ICON_SRC" "$APPDIR/.DirIcon"

# AppRun.
cp "$PACKAGING_DIR/templates/appimage/AppRun" "$APPDIR/AppRun"
chmod 755 "$APPDIR/AppRun"

echo "== сборка .AppImage =="
# --appimage-extract-and-run: не требуем FUSE на сборочной машине.
# --runtime-file: используем скачанный рантайм (см. выше).
ARCH=x86_64 VERSION="$VERSION" \
  "$APPIMAGETOOL" --appimage-extract-and-run \
  --runtime-file "$RUNTIME" "$APPDIR" "$OUT"

rm -rf "$APPDIR"
write_sha256 "$OUT"
log "$(basename "$OUT")"
