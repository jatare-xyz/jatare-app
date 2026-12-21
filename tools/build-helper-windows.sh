#!/usr/bin/env bash
#
# Сборка привилегированного helper'а туннеля для Windows.
#
# Helper (native/helper-windows) — отдельный исполняемый файл, который
# устанавливается службой Windows (`jatare-helper`, LocalSystem) и держит
# туннель AmneziaWG через Wintun. Собирается статически (CGO_ENABLED=0).
#
# Сборка идёт **на Windows** (или в CI на windows-раннере): кросс-компиляция с
# Linux не поддерживается намеренно — приложение для Windows тоже собирается
# только на Windows (нужен Visual Studio), поэтому helper собирается там же.
#
# Результат — native/helper-windows/jatare-helper.exe. `flutter build windows`
# кладёт его в бандл рядом с приложением (см. windows/runner/CMakeLists.txt).
#
# Требуется: Go 1.25+.
#
# Использование:
#   tools/build-helper-windows.sh
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/native/helper-windows"
OUT="$SRC/jatare-helper.exe"

GO_BIN="${GO_BIN:-go}"
if ! command -v "$GO_BIN" >/dev/null 2>&1; then
  echo "!! не найден Go ($GO_BIN). Установите Go 1.25+." >&2
  exit 1
fi

# GOPATH/GOMODCACHE: в CI заданы по умолчанию; локально можно переопределить.
export GOPATH="${GOPATH:-$(go env GOPATH)}"
export GOFLAGS="${GOFLAGS:--mod=mod}"

cd "$SRC"
echo "== сборка helper для Windows (amd64) =="
CGO_ENABLED=0 GOOS=windows GOARCH=amd64 \
  "$GO_BIN" build \
    -trimpath \
    -buildvcs=false \
    -ldflags="-s -w" \
    -o "$OUT" \
    .

echo "== готово =="
ls -la "$OUT"
