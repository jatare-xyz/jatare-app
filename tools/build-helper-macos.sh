#!/usr/bin/env bash
#
# Сборка привилегированного helper'а туннеля для macOS.
#
# Helper (native/helper-macos) — отдельный исполняемый файл, который
# устанавливается launchd-демоном (`xyz.jatare.helper`, root) и держит туннель
# AmneziaWG через utun. Собирается статически (CGO_ENABLED=0).
#
# Чистый Go, поэтому кросс-компиляция с Linux работает: скрипт собирает обе
# архитектуры (arm64 и amd64) и, если доступен `lipo` (на macOS), склеивает их
# в универсальный бинарник `jatare-helper`. На Linux `lipo` нет — остаются два
# отдельных бинарника, а склейка делается позже в tools/build-macos.sh на
# macOS-раннере.
#
# Результат (в native/helper-macos/):
#   jatare-helper-darwin-arm64, jatare-helper-darwin-amd64 — закоммичены;
#   jatare-helper — универсальный (только на macOS).
#
# Требуется: Go 1.25+.
#
# Использование:
#   tools/build-helper-macos.sh
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/native/helper-macos"

GO_BIN="${GO_BIN:-go}"
if ! command -v "$GO_BIN" >/dev/null 2>&1; then
  echo "!! не найден Go ($GO_BIN). Установите Go 1.25+." >&2
  exit 1
fi

export GOPATH="${GOPATH:-$("$GO_BIN" env GOPATH)}"
export GOFLAGS="${GOFLAGS:--mod=mod}"

cd "$SRC"

build_arch() {
  local arch="$1"
  local out="jatare-helper-darwin-$arch"
  echo "== сборка helper для macOS ($arch) =="
  CGO_ENABLED=0 GOOS=darwin GOARCH="$arch" \
    "$GO_BIN" build \
      -trimpath \
      -buildvcs=false \
      -ldflags="-s -w" \
      -o "$out" \
      .
  ls -la "$out"
}

build_arch arm64
build_arch amd64

# Универсальный бинарник — только там, где есть lipo (macOS).
if command -v lipo >/dev/null 2>&1; then
  echo "== склейка универсального бинарника (lipo) =="
  lipo -create -output jatare-helper \
    jatare-helper-darwin-arm64 jatare-helper-darwin-amd64
  ls -la jatare-helper
else
  echo "  (lipo не найден — универсальный бинарник не собираем; это сделает"
  echo "   tools/build-macos.sh на macOS)"
fi

echo "== готово =="
