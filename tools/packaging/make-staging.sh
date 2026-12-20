#!/usr/bin/env bash
#
# Сборка staging-дерева (общая для всех форматов). Вызывается из
# tools/build-linux.sh. Переменные VERSION/STAGING/DIST обязательны.
#
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=common.sh
source "$HERE/common.sh"

: "${STAGING:?STAGING не задан}"
build_staging "$STAGING"
log "staging готов: $STAGING"
