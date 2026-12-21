#!/usr/bin/env bash
#
# Сборка приложения Jatare под Windows.
#
# Собирает:
#   1. helper туннеля (native/helper-windows → jatare-helper.exe);
#   2. Flutter-приложение (flutter build windows --release);
#   3. упаковывает бандл в .zip (с версией в имени).
#
# Сборка идёт **на Windows** (нужен Visual Studio с «Desktop development with
# C++» и Go 1.25+). Обычно это делает GitHub Actions (windows-раннер); локально
# скрипт нужен для отладки.
#
# wintun.dll (драйвер TUN) уже лежит в windows/third_party/wintun/ и попадает в
# бандл через windows/CMakeLists.txt.
#
# Использование:
#   tools/build-windows.sh --version 0.5.0
#   tools/build-windows.sh --version 0.5.0 --build 5
#   tools/build-windows.sh --version 0.5.0 --no-build   # готовый бандл
#
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"

VERSION=""
BUILD=""
DO_BUILD=1
FLUTTER_DIR="${FLUTTER_DIR:-}"

usage() { sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }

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
  ( cd "$ROOT" && flutter build windows --release \
      --build-name "$VERSION" --build-number "$BUILD" \
      --dart-define=APP_VERSION="$VERSION" --dart-define=APP_BUILD="$BUILD" )
fi

BUNDLE="$ROOT/build/windows/x64/runner/Release"
if [ ! -f "$BUNDLE/jatare_app.exe" ]; then
  echo "!! не найден собранный бандл: $BUNDLE" >&2
  exit 1
fi

echo "== упаковка в .zip =="
OUT="$DIST/jatare-${VERSION}-${BUILD}-windows-x64.zip"
rm -f "$OUT"
# На Windows-раннере нет `zip`, зато есть PowerShell (Compress-Archive). Если
# запускаем на Unix (отладка) — используем zip.
if command -v zip >/dev/null 2>&1; then
  ( cd "$BUNDLE" && zip -r -q "$OUT" . )
else
  # Шаг CI выполняется в Git Bash (MSYS), где пути имеют вид `/d/a/...`, а
  # PowerShell/Compress-Archive таких путей не понимает (читает их как
  # `\d\a\...`). Переводим в Windows-формат через cygpath.
  if command -v cygpath >/dev/null 2>&1; then
    WIN_BUNDLE="$(cygpath -w "$BUNDLE")"
    WIN_OUT="$(cygpath -w "$OUT")"
  else
    WIN_BUNDLE="$BUNDLE"
    WIN_OUT="$OUT"
  fi
  powershell.exe -NoProfile -NonInteractive -Command \
    "Compress-Archive -Path '$WIN_BUNDLE\\*' -DestinationPath '$WIN_OUT' -Force"
fi
[ -f "$OUT" ] || { echo "!! не удалось создать архив: $OUT" >&2; exit 1; }
write_sha256() {
  local file="$1"
  ( cd "$(dirname "$file")" && sha256sum "$(basename "$file")" > "$(basename "$file").sha256" )
}
write_sha256 "$OUT"

echo "== готово: $OUT =="
ls -la "$OUT" "$OUT.sha256"
