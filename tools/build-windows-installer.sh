#!/usr/bin/env bash
#
# Сборка установщика Jatare для Windows (MSI, WiX Toolset v3).
#
# Берёт готовый бандл `flutter build windows --release`
# (build/windows/x64/runner/Release), генерирует список файлов, компилирует
# WiX-исходники и получает `jatare-<версия>-<build>-windows-x64.msi`:
#   * приложение в %ProgramFiles%\Jatare\;
#   * привилегированная служба туннеля `jatare-helper` (LocalSystem, автозапуск);
#   * ярлык «Jatare» в меню «Пуск»;
#   * запись в «Установка и удаление программ» с версией и деинсталлятором.
#
# Требуется WiX Toolset v3 (candle.exe/light.exe). На windows-раннере GitHub
# Actions он предустановлен (переменная WIX, каталог bin добавлен в PATH).
#
# Сборка идёт **только на Windows** (как и само приложение — нужен Visual
# Studio). Запускается из build-all.sh либо вручную из Git Bash.
#
# Использование:
#   tools/build-windows-installer.sh --version 0.6.0
#   tools/build-windows-installer.sh --version 0.6.0 --build 5
#   tools/build-windows-installer.sh --version 0.6.0 --bundle <путь>   # готовый бандл
#   tools/build-windows-installer.sh --version 0.6.0 --out dist/0.6.0
#
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
WIXSRC="$HERE/packaging/windows"

VERSION=""
BUILD=""
BUNDLE=""
OUT=""

usage() { sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }

while [ $# -gt 0 ]; do
  case "$1" in
    --version) VERSION="${2:-}"; shift 2 ;;
    --build)   BUILD="${2:-}"; shift 2 ;;
    --bundle)  BUNDLE="${2:-}"; shift 2 ;;
    --out)     OUT="${2:-}"; shift 2 ;;
    -h|--help) usage ;;
    *) echo "!! неизвестный аргумент: $1" >&2; usage ;;
  esac
done

log() { printf '   %s\n' "$*"; }
die() { printf '!! %s\n' "$*" >&2; exit 1; }

# --- Версия -----------------------------------------------------------------

if [ -z "$VERSION" ]; then
  VERSION="$(sed -n 's/^version:[[:space:]]*\([^+[:space:]]*\).*/\1/p' "$ROOT/pubspec.yaml" | head -1)"
fi
if [ -z "$BUILD" ]; then
  BUILD="$(sed -n 's/^version:[[:space:]]*[^+]*+\([0-9]*\).*/\1/p' "$ROOT/pubspec.yaml" | head -1)"
fi
BUILD="${BUILD:-1}"
[ -n "$VERSION" ] || die "не задана версия (--version)"

case "$VERSION" in
  [0-9]*.[0-9]*.[0-9]*) ;;
  *) die "MSI требует версию вида X.Y.Z, получено: $VERSION" ;;
esac

# --- Платформа и пути -------------------------------------------------------

case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) ;;
  *) die "сборка установщика Windows возможна только на Windows (WiX Toolset)" ;;
esac

BUNDLE="${BUNDLE:-$ROOT/build/windows/x64/runner/Release}"
[ -f "$BUNDLE/jatare_app.exe" ] || die "не найден бандл приложения: $BUNDLE/jatare_app.exe (сначала flutter build windows --release)"
[ -f "$BUNDLE/jatare-helper.exe" ] || die "в бандле нет jatare-helper.exe: $BUNDLE"

DIST="${OUT:-$ROOT/dist/$VERSION}"
mkdir -p "$DIST"
OUTMSI="$DIST/jatare-${VERSION}-${BUILD}-windows-x64.msi"

# WiX принимает Windows-пути; в Git Bash (MSYS) переводим через cygpath.
winpath() {
  if command -v cygpath >/dev/null 2>&1; then cygpath -w "$1"; else printf '%s' "$1"; fi
}

# Python — программа Windows, поэтому запускаем её через cmd.exe: так она
# получает Windows-пути (в Git Bash путь вида /d/... она не понимает).
# На windows-раннере есть `python`; локально может быть только `python3`/`py`.
find_python() {
  for candidate in python python3 py; do
    if command -v "$candidate" >/dev/null 2>&1; then printf '%s' "$candidate"; return 0; fi
  done
  return 1
}

# --- Поиск WiX --------------------------------------------------------------

find_wix_tool() {
  local tool="$1"
  if command -v "$tool.exe" >/dev/null 2>&1; then command -v "$tool.exe"; return 0; fi
  if command -v "$tool" >/dev/null 2>&1; then command -v "$tool"; return 0; fi
  if [ -n "${WIX:-}" ] && [ -f "$WIX/bin/$tool.exe" ]; then printf '%s' "$WIX/bin/$tool.exe"; return 0; fi
  return 1
}

CANDLE="$(find_wix_tool candle)" || die "не найден candle.exe — установите WiX Toolset v3 (https://wixtoolset.org/)"
LIGHT="$(find_wix_tool light)" || die "не найден light.exe — установите WiX Toolset v3"
log "WiX: $CANDLE"

# --- Генерация списка файлов бандла -----------------------------------------

PYTHON="$(find_python)" || die "не найден Python — нужен для генерации списка файлов установщика"
GEN="$DIST/.wix-bundle.wxs"
echo "== список файлов бандла =="
# Пути — явно Windows (winpath): Python на Windows не понимает /d/...
"$PYTHON" "$(winpath "$WIXSRC/harvest-bundle.py")" \
  --source "$(winpath "$BUNDLE")" \
  --output "$(winpath "$GEN")" \
  --exclude 'jatare-helper.exe' \
  --exclude '*.pdb'

# RTF-лицензия для экрана EULA: пересобираем из LICENSE.
"$PYTHON" "$(winpath "$WIXSRC/make-license-rtf.py")" \
  --input "$(winpath "$ROOT/LICENSE")" --output "$(winpath "$WIXSRC/license.rtf")"

# --- Компиляция и линковка --------------------------------------------------

OBJ="$DIST/.wix-product.wixobj"

echo "== candle (компиляция) =="
"$CANDLE" \
  -nologo -arch x64 -ext WixUIExtension -ext WixUtilExtension \
  -dVersion="$VERSION" \
  -dSourceDir="$(winpath "$BUNDLE")" \
  -dGeneratedBundle="$(winpath "$GEN")" \
  -dIconPath="$(winpath "$ROOT/windows/runner/resources/app_icon.ico")" \
  -dLicenseRtf="$(winpath "$WIXSRC/license.rtf")" \
  -o "$(winpath "$OBJ")" \
  "$(winpath "$WIXSRC/Product.wxs")"

echo "== light (линковка MSI) =="
"$LIGHT" \
  -nologo -ext WixUIExtension -ext WixUtilExtension \
  -cultures:ru-ru \
  -loc "$(winpath "$WIXSRC/Bundle.ru-ru.wxl")" \
  -o "$(winpath "$OUTMSI")" \
  "$(winpath "$OBJ")"

rm -f "$GEN" "$OBJ"
[ -f "$OUTMSI" ] || die "не удалось создать MSI: $OUTMSI"

write_sha256() {
  local file="$1"
  ( cd "$(dirname "$file")" && sha256sum "$(basename "$file")" > "$(basename "$file").sha256" )
}
write_sha256 "$OUTMSI"

echo "== готово: $OUTMSI =="
ls -la "$OUTMSI" "$OUTMSI.sha256"
