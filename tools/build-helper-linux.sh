#!/usr/bin/env bash
#
# Сборка привилегированного helper'а туннеля для Linux.
#
# Helper (native/helper-linux) — отдельный исполняемый файл, который приложение
# запускает через pkexec (polkit). Он создаёт TUN-устройство, настраивает
# маршруты/DNS и держит ядро amneziawg-go. Собирается статически, чтобы не
# зависеть от библиотек хоста.
#
# Результат кладётся в native/helper-linux/jatare-helper и коммитится — чтобы
# `flutter build linux` собирался без Go-тулчейна (как libwg-go.so для Android).
#
# Требуется: Go 1.25+ (для Linux патч CLOCK_BOOTTIME не обязателен, но
# рекомендуется — см. tools/patch-go.sh).
#
# Использование:
#   tools/build-helper-linux.sh [GOARCH]
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/native/helper-linux"
OUT="$SRC/jatare-helper"

GO_BIN="${GO_BIN:-/mnt/Storage/toolchain/go/go/bin/go}"
GOARCH="${1:-$(uname -m)}"
case "$GOARCH" in
  x86_64|amd64) GOARCH=amd64 ;;
  aarch64|arm64) GOARCH=arm64 ;;
esac

export GOPATH="${GOPATH:-/mnt/Storage/toolchain/gopath}"
export GOMODCACHE="$GOPATH/pkg/mod"
export GOFLAGS="-mod=mod"

cd "$SRC"
echo "== сборка helper ($GOARCH) =="
CGO_ENABLED=0 GOOS=linux GOARCH="$GOARCH" \
  "$GO_BIN" build \
    -trimpath \
    -buildvcs=false \
    -ldflags="-s -w" \
    -o "$OUT" \
    .

echo "== готово =="
ls -la "$OUT"
file "$OUT"
