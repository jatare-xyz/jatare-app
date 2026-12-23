#!/usr/bin/env bash
#
# Сборка приложения под Linux и упаковка в .deb, .rpm, pacman (.pkg.tar.zst) и
# .AppImage одной командой, с указанием версии.
#
# По умолчанию сборка идёт в контейнере (docker, Debian 12) ради переносимости
# по glibc: локальная Arch-машина тянет glibc новее, чем Debian 12/Ubuntu 22.04.
# Флаг --native собирает на хосте.
#
# Использование:
#   tools/build-linux.sh --version 0.2.0
#   tools/build-linux.sh --version 0.2.0 --build 5
#   tools/build-linux.sh --version 0.2.0 --formats deb,rpm
#   tools/build-linux.sh --version 0.2.0 --native
#   tools/build-linux.sh --version 0.2.0 --no-build      # готовый бандл
#   tools/build-linux.sh --version 0.2.0 --base ubuntu:22.04
#
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
PACKAGING="$HERE/packaging"

VERSION=""
BUILD=""
FORMATS="deb,rpm,pacman,appimage"
MODE="docker"           # docker | native
DO_BUILD=1
BASE_IMAGE="${BASE_IMAGE:-debian:12}"
FLUTTER_DIR="${FLUTTER_DIR:-/mnt/Storage/Flutter/flutter}"
PUB_CACHE="${PUB_CACHE:-/mnt/Storage/toolchain/pub-cache}"
LICENSE_ID="${LICENSE_ID:-MIT}"
ARCH="x86_64"
IMAGE="jatare-linux-packager:${BASE_IMAGE//[:\/]/_}"

usage() { sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }

while [ $# -gt 0 ]; do
  case "$1" in
    --version)   VERSION="${2:-}"; shift 2 ;;
    --build)     BUILD="${2:-}"; shift 2 ;;
    --formats)   FORMATS="${2:-}"; shift 2 ;;
    --native)    MODE="native"; shift ;;
    --no-build)  DO_BUILD=0; shift ;;
    --base)      BASE_IMAGE="${2:-}"; shift 2 ;;
    -h|--help)   usage ;;
    *) echo "!! неизвестный аргумент: $1" >&2; usage ;;
  esac
done

# Версия: --version или из pubspec.yaml.
if [ -z "$VERSION" ]; then
  VERSION="$(sed -n 's/^version:[[:space:]]*\([^+[:space:]]*\).*/\1/p' "$ROOT/pubspec.yaml" | head -1)"
fi
if [ -z "$BUILD" ]; then
  BUILD="$(sed -n 's/^version:[[:space:]]*[^+]*+\([0-9]*\).*/\1/p' "$ROOT/pubspec.yaml" | head -1)"
fi
BUILD="${BUILD:-1}"
[ -n "$VERSION" ] || { echo "!! не задана версия (--version)" >&2; exit 1; }

DIST="$ROOT/dist/$VERSION"
echo "== Jatare $VERSION (build $BUILD) =="
echo "   форматы: $FORMATS"
echo "   режим:   $MODE${MODE:+ }$([ "$MODE" = docker ] && echo "($BASE_IMAGE)")"
echo "   вывод:   $DIST"

# --- Сборка приложения ------------------------------------------------------

build_bundle_native() {
  echo "== flutter build linux --release =="
  export PATH="$FLUTTER_DIR/bin:$PATH"
  export PUB_CACHE
  # Символы Dart (--split-debug-info) — для читаемых крэшей в GlitchTip.
  local symbols="$ROOT/build/symbols/linux"
  mkdir -p "$symbols"
  ( cd "$ROOT" && flutter build linux --release \
      --split-debug-info="$symbols" \
      --build-name "$VERSION" --build-number "$BUILD" \
      --dart-define=APP_VERSION="$VERSION" --dart-define=APP_BUILD="$BUILD" \
      --dart-define=SENTRY_DSN="${SENTRY_DSN:-}" )
}

run_packaging_native() {
  mkdir -p "$DIST"
  local staging="$DIST/.staging"
  export VERSION BUILD STAGING="$staging" DIST LICENSE_ID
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
  rm -rf "$staging"
}

if [ "$MODE" = native ]; then
  [ "$DO_BUILD" = 1 ] && build_bundle_native
  run_packaging_native
  echo "== готово: $DIST =="
  ls -1 "$DIST"/*.deb "$DIST"/*.rpm "$DIST"/*.pkg.tar.zst "$DIST"/*.AppImage 2>/dev/null || true
  exit 0
fi

# --- Сборка в контейнере ----------------------------------------------------

need_docker() { command -v docker >/dev/null 2>&1 || { echo "!! нужен docker" >&2; exit 1; }; }
need_docker

echo "== подготовка образа сборщика =="
docker build \
  --build-arg "BASE_IMAGE=$BASE_IMAGE" \
  -t "$IMAGE" \
  "$PACKAGING/docker"

echo "== сборка в контейнере =="
docker run --rm \
  --user "$(id -u):$(id -g)" \
  -e HOME=/tmp \
  -e VERSION="$VERSION" \
  -e BUILD="$BUILD" \
  -e FORMATS="$FORMATS" \
  -e DO_BUILD="$DO_BUILD" \
  -e LICENSE_ID="$LICENSE_ID" \
  -e FLUTTER_DIR="$FLUTTER_DIR" \
  -e PUB_CACHE="$PUB_CACHE" \
  -v "$ROOT":/work \
  -v "$FLUTTER_DIR":"$FLUTTER_DIR" \
  -v "$PUB_CACHE":"$PUB_CACHE" \
  -w /work \
  "$IMAGE" \
  bash /work/tools/packaging/container-build.sh

echo "== готово: $DIST =="
ls -1 "$DIST"/*.deb "$DIST"/*.rpm "$DIST"/*.pkg.tar.zst "$DIST"/*.AppImage 2>/dev/null || true
