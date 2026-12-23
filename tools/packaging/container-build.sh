#!/usr/bin/env bash
#
# Сборка пакетов внутри контейнера (см. tools/packaging/docker/Dockerfile).
# Вызывается из tools/build-linux.sh. Проект смонтирован в /work, Flutter — в
# /flutter, pub-cache — в /pub-cache.
#
set -euo pipefail

ROOT=/work
PACKAGING="$ROOT/tools/packaging"
DIST="$ROOT/dist/$VERSION"

# Flutter в PATH и окружении. SDK и pub-cache смонтированы по тем же путям, что
# на хосте (см. tools/build-linux.sh), поэтому package_config.json не ломается.
export PUB_CACHE="${PUB_CACHE:-$HOME/.pub-cache}"
if [ -n "${FLUTTER_DIR:-}" ]; then
  export FLUTTER_ROOT="$FLUTTER_DIR"
  export PATH="$FLUTTER_DIR/bin:$PATH"
fi

if [ "${DO_BUILD:-1}" = 1 ]; then
  echo "== flutter build linux --release (контейнер) =="
  # Чистим Linux-сборку: CMakeCache.txt из хостовой сборки указывает на путь
  # хоста и конфликтует с путём внутри контейнера (/work).
  rm -rf "$ROOT/build/linux"
  # Символы Dart (--split-debug-info) — для читаемых крэшей в GlitchTip.
  mkdir -p "$ROOT/build/symbols/linux"
  ( cd "$ROOT" && flutter build linux --release \
      --split-debug-info="$ROOT/build/symbols/linux" \
      --build-name "$VERSION" --build-number "$BUILD" \
      --dart-define=APP_VERSION="$VERSION" --dart-define=APP_BUILD="$BUILD" \
      --dart-define=SENTRY_DSN="${SENTRY_DSN:-}" )
fi

mkdir -p "$DIST"
export VERSION BUILD STAGING="$DIST/.staging" DIST LICENSE_ID
bash "$PACKAGING/make-staging.sh"

for fmt in ${FORMATS//,/ }; do
  case "$fmt" in
    deb)      bash "$PACKAGING/make-deb.sh" ;;
    rpm)      bash "$PACKAGING/make-rpm.sh" ;;
    pacman)   bash "$PACKAGING/make-pacman.sh" ;;
    appimage) bash "$PACKAGING/make-appimage.sh" ;;
    *) echo "!! неизвестный формат: $fmt" >&2; exit 1 ;;
  esac
done

rm -rf "$STAGING"
