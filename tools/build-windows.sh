#!/usr/bin/env bash
#
# Сборка приложения Jatare под Windows и упаковка в MSI-установщик.
#
# Собирает:
#   1. helper туннеля (native/helper-windows → jatare-helper.exe);
#   2. Flutter-приложение (flutter build windows --release);
#   3. установщик `jatare-<версия>-<build>-windows-x64.msi` (WiX Toolset v3) —
#      приложение в %ProgramFiles%\Jatare\, служба туннеля, ярлык в меню «Пуск»,
#      запись в «Установка и удаление программ».
#
# Сборка идёт **на Windows** (нужен Visual Studio с «Desktop development with
# C++», Go 1.26+ и WiX Toolset v3). Обычно это делает GitHub Actions
# (windows-раннер); локально скрипт нужен для отладки.
#
# wintun.dll (драйвер TUN) уже лежит в windows/third_party/wintun/ и попадает в
# бандл через windows/CMakeLists.txt.
#
# Использование:
#   tools/build-windows.sh --version 0.6.0
#   tools/build-windows.sh --version 0.6.0 --build 5
#   tools/build-windows.sh --version 0.6.0 --no-build   # готовый бандл
#
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"

VERSION=""
BUILD=""
DO_BUILD=1
FLUTTER_DIR="${FLUTTER_DIR:-}"

usage() { sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }

while [ $# -gt 0 ]; do
  case "$1" in
    --version)  VERSION="${2:-}"; shift 2 ;;
    --build)    BUILD="${2:-}"; shift 2 ;;
    --no-build) DO_BUILD=0; shift ;;
    -h|--help)  usage ;;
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
mkdir -p "$DIST"

if [ -n "$FLUTTER_DIR" ]; then
  export PATH="$FLUTTER_DIR/bin:$PATH"
fi

if [ "$DO_BUILD" = 1 ]; then
  echo "== сборка helper туннеля =="
  bash "$HERE/build-helper-windows.sh"

  echo "== flutter build windows --release =="
  # Символы Dart (--split-debug-info) — для читаемых крэшей в GlitchTip;
  # загружает их sentry_dart_plugin при релизной сборке в CI.
  SYMBOLS="$ROOT/build/symbols/windows"
  mkdir -p "$SYMBOLS"
  ( cd "$ROOT" && flutter build windows --release \
      --split-debug-info="$SYMBOLS" \
      --build-name "$VERSION" --build-number "$BUILD" \
      --dart-define=APP_VERSION="$VERSION" --dart-define=APP_BUILD="$BUILD" \
      --dart-define=SENTRY_DSN="${SENTRY_DSN:-}" )
fi

BUNDLE="$ROOT/build/windows/x64/runner/Release"
if [ ! -f "$BUNDLE/jatare_app.exe" ]; then
  echo "!! не найден собранный бандл: $BUNDLE" >&2
  exit 1
fi

echo "== упаковка в MSI (WiX) =="
bash "$HERE/build-windows-installer.sh" \
  --version "$VERSION" --build "$BUILD" \
  --bundle "$BUNDLE" --out "$DIST"

OUT="$DIST/jatare-${VERSION}-${BUILD}-windows-x64.msi"
[ -f "$OUT" ] || { echo "!! не удалось создать установщик: $OUT" >&2; exit 1; }

echo "== готово: $OUT =="
ls -la "$OUT" "$OUT.sha256"
