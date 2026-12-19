#!/usr/bin/env bash
#
# Патч рантайма Go: CLOCK_MONOTONIC -> CLOCK_BOOTTIME.
#
# Как в официальном клиенте AmneziaWG: чтобы таймеры туннеля учитывали время
# сна устройства. Патч трогает только ассемблерные исходники рантайма для Linux.
#
# Использование:
#   tools/patch-go.sh /path/to/go
#
set -euo pipefail

GO_ROOT="${1:?укажите путь к установке Go, например /usr/local/go}"
RT="$GO_ROOT/src/runtime"

if [[ ! -d "$RT" ]]; then
  echo "!! не найден рантайм: $RT" >&2
  exit 1
fi

patch_arm64() {
  local f="$RT/sys_linux_arm64.s"
  sed -i 's/#define CLOCK_MONOTONIC 1/#define CLOCK_BOOTTIME 7/' "$f"
  sed -i 's/\$CLOCK_MONOTONIC, R0/\$CLOCK_BOOTTIME, R0/' "$f"
}

patch_arm() {
  local f="$RT/sys_linux_arm.s"
  sed -i 's/#define CLOCK_MONOTONIC\t1/#define CLOCK_BOOTTIME\t7/' "$f"
  sed -i 's/\$CLOCK_MONOTONIC, R0/\$CLOCK_BOOTTIME, R0/' "$f"
}

patch_amd64() {
  local f="$RT/sys_linux_amd64.s"
  sed -i 's/MOVL\t\$1, DI \/\/ CLOCK_MONOTONIC/MOVL\t$7, DI \/\/ CLOCK_BOOTTIME/' "$f"
}

patch_386() {
  local f="$RT/sys_linux_386.s"
  sed -i 's/MOVL\t\$1, 0(SP)\t\/\/ CLOCK_MONOTONIC/MOVL\t$7, 0(SP)\t\/\/ CLOCK_BOOTTIME/' "$f"
  sed -i 's/MOVL\t\$1, BX\t\t\/\/ CLOCK_MONOTONIC/MOVL\t$7, BX\t\t\/\/ CLOCK_BOOTTIME/' "$f"
}

patch_arm64
patch_arm
patch_amd64
patch_386

echo "== патч применён =="
grep -n "CLOCK_BOOTTIME" "$RT"/sys_linux_arm64.s "$RT"/sys_linux_arm.s "$RT"/sys_linux_amd64.s "$RT"/sys_linux_386.s
