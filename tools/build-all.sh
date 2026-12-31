#!/usr/bin/env bash
#
# Сборка приложения Jatare под все поддерживаемые платформы одной командой.
#
# Платформы:
#   linux   — пакеты .deb/.rpm/pacman (.pkg.tar.zst)/.AppImage
#             (делегируется в tools/build-linux.sh, по умолчанию в контейнере);
#   android — APK (flutter build apk --release);
#   windows — установщик MSI (flutter build windows + WiX Toolset v3;
#             только на Windows);
#   macos   — .dmg (flutter build macos + ad-hoc подпись; только на macOS).
#
# Всё складывается в общий каталог dist/<версия>/ вместе с контрольными суммами
# (.sha256). Версия и build-number задаются один раз и используются всеми
# платформами.
#
# Использование:
#   tools/build-all.sh --version 0.2.0
#   tools/build-all.sh --version 0.2.0 --build 5
#   tools/build-all.sh --version 0.2.0 --platforms android
#   tools/build-all.sh --version 0.2.0 --platforms linux --formats deb,rpm
#   tools/build-all.sh --version 0.2.0 --platforms windows
#   tools/build-all.sh --version 0.2.0 --platforms macos
#   tools/build-all.sh --version 0.2.0 --linux-native     # Linux без docker
#   tools/build-all.sh --version 0.2.0 --check            # перед сборкой analyze+test
#
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"

VERSION=""
BUILD=""
PLATFORMS="linux,android"
DO_CHECK=0
LICENSE_ID="${LICENSE_ID:-MIT}"

# Флаги, пробрасываемые в tools/build-linux.sh (пусто → его собственные
# значения по умолчанию).
LINUX_MODE=""          # "" (docker) | native
LINUX_FORMATS=""       # "" → deb,rpm,pacman,appimage
LINUX_BASE=""          # "" → debian:12
LINUX_NO_BUILD=0

# Окружение сборки. Значения по умолчанию — как в «Окружении сборки» плана
# (тулчейн развёрнут в /mnt/Storage). Любое можно переопределить переменной.
FLUTTER_DIR="${FLUTTER_DIR:-/mnt/Storage/Flutter/flutter}"
PUB_CACHE="${PUB_CACHE:-/mnt/Storage/toolchain/pub-cache}"
ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-/mnt/Storage/Android/Sdk}"
GRADLE_USER_HOME="${GRADLE_USER_HOME:-/mnt/Storage/toolchain/gradle}"
JAVA_HOME="${JAVA_HOME:-/mnt/Storage/toolchain/jdk/jdk-21.0.13.1+2}"

usage() { sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }

while [ $# -gt 0 ]; do
  case "$1" in
    --version)        VERSION="${2:-}"; shift 2 ;;
    --build)          BUILD="${2:-}"; shift 2 ;;
    --platforms)      PLATFORMS="${2:-}"; shift 2 ;;
    --formats)        LINUX_FORMATS="${2:-}"; shift 2 ;;
    --license)        LICENSE_ID="${2:-}"; shift 2 ;;
    --linux-native)   LINUX_MODE="native"; shift ;;
    --linux-no-build) LINUX_NO_BUILD=1; shift ;;
    --base)           LINUX_BASE="${2:-}"; shift 2 ;;
    --check)          DO_CHECK=1; shift ;;
    -h|--help)        usage ;;
    *) echo "!! неизвестный аргумент: $1" >&2; usage ;;
  esac
done

# --- Утилиты ----------------------------------------------------------------

log() { printf '  %s\n' "$*"; }
die() { printf '!! %s\n' "$*" >&2; exit 1; }

write_sha256() {
  local file="$1"
  ( cd "$(dirname "$file")" && sha256sum "$(basename "$file")" > "$(basename "$file").sha256" )
}

# Есть ли платформа в списке PLATFORMS (запятые по краям для точного совпадения).
want() { case ",$PLATFORMS," in *",$1,"*) return 0 ;; *) return 1 ;; esac; }

# --- Версия: --version или из pubspec.yaml ----------------------------------

if [ -z "$VERSION" ]; then
  VERSION="$(sed -n 's/^version:[[:space:]]*\([^+[:space:]]*\).*/\1/p' "$ROOT/pubspec.yaml" | head -1)"
fi
if [ -z "$BUILD" ]; then
  BUILD="$(sed -n 's/^version:[[:space:]]*[^+]*+\([0-9]*\).*/\1/p' "$ROOT/pubspec.yaml" | head -1)"
fi
BUILD="${BUILD:-1}"
[ -n "$VERSION" ] || die "не задана версия (--version)"

# Проверяем список платформ заранее, чтобы не собирать половину впустую.
for p in ${PLATFORMS//,/ }; do
  case "$p" in
    linux|android|windows|macos) ;;
    *) die "неизвестная платформа: $p (доступны: linux, android, windows, macos)" ;;
  esac
done

DIST="$ROOT/dist/$VERSION"
mkdir -p "$DIST"

echo "== Jatare $VERSION (build $BUILD) =="
echo "   платформы: $PLATFORMS"
echo "   вывод:     $DIST"

# --- Общая проверка (необязательно) -----------------------------------------

run_check() {
  echo "== flutter analyze && flutter test =="
  export PATH="$FLUTTER_DIR/bin:$PATH"
  export PUB_CACHE
  ( cd "$ROOT" && flutter analyze && flutter test )
}

# --- Linux ------------------------------------------------------------------

build_linux() {
  echo "== Linux: пакеты (tools/build-linux.sh) =="
  local args=(--version "$VERSION" --build "$BUILD")
  [ -n "$LINUX_FORMATS" ] && args+=(--formats "$LINUX_FORMATS")
  [ "$LINUX_MODE" = native ] && args+=(--native)
  [ "$LINUX_NO_BUILD" = 1 ] && args+=(--no-build)
  [ -n "$LINUX_BASE" ] && args+=(--base "$LINUX_BASE")

  export LICENSE_ID FLUTTER_DIR PUB_CACHE
  bash "$HERE/build-linux.sh" "${args[@]}"
}

# --- Android ----------------------------------------------------------------

build_android() {
  echo "== Android: flutter build apk --release =="
  export PATH="$FLUTTER_DIR/bin:$PATH"
  export ANDROID_SDK_ROOT
  export ANDROID_HOME="$ANDROID_SDK_ROOT"
  export GRADLE_USER_HOME PUB_CACHE JAVA_HOME
  export PATH="$JAVA_HOME/bin:$PATH"

  command -v flutter >/dev/null 2>&1 || die "не найден flutter (FLUTTER_DIR=$FLUTTER_DIR)"

  # Символы Dart (--split-debug-info): нужны, чтобы крэш-репорты в GlitchTip
  # читались со стектрейсом. Загружает их sentry_dart_plugin при релизной сборке
  # (в CI), локально они просто остаются в build/symbols/android.
  local symbols="$ROOT/build/symbols/android"
  mkdir -p "$symbols"

  ( cd "$ROOT" && flutter build apk --release \
      --target-platform android-arm64,android-x64 \
      --split-debug-info="$symbols" \
      --build-name "$VERSION" --build-number "$BUILD" \
      --dart-define=APP_VERSION="$VERSION" --dart-define=APP_BUILD="$BUILD" \
      --dart-define=SENTRY_DSN="${SENTRY_DSN:-}" )

  local apk="$ROOT/build/app/outputs/flutter-apk/app-release.apk"
  [ -f "$apk" ] || die "APK не найден: $apk"

  local out="$DIST/jatare-${VERSION}-${BUILD}-android.apk"
  cp "$apk" "$out"
  write_sha256 "$out"
  log "$(basename "$out")"
}

# --- Windows ----------------------------------------------------------------

build_windows() {
  echo "== Windows: установщик MSI (flutter build windows + WiX) =="
  # Сборка под Windows возможна только на Windows (нужен Visual Studio).
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*) ;;
    *) die "сборка Windows возможна только на Windows (нужен Visual Studio)" ;;
  esac

  local args=(--version "$VERSION" --build "$BUILD")
  export FLUTTER_DIR

  bash "$HERE/build-windows.sh" "${args[@]}"

  local out="$DIST/jatare-${VERSION}-${BUILD}-windows-x64.msi"
  [ -f "$out" ] || die "установщик Windows не найден: $out"
  log "$(basename "$out")"
}

# --- macOS ------------------------------------------------------------------

build_macos() {
  echo "== macOS: .dmg (flutter build macos + ad-hoc подпись) =="
  # Сборка под macOS возможна только на macOS (нужен Xcode).
  case "$(uname -s)" in
    Darwin) ;;
    *) die "сборка macOS возможна только на macOS (нужен Xcode)" ;;
  esac

  local args=(--version "$VERSION" --build "$BUILD")
  export FLUTTER_DIR

  bash "$HERE/build-macos.sh" "${args[@]}"

  local out="$DIST/jatare-${VERSION}-${BUILD}-macos-universal.dmg"
  [ -f "$out" ] || die "образ macOS не найден: $out"
  log "$(basename "$out")"
}

# --- Сборка -----------------------------------------------------------------

[ "$DO_CHECK" = 1 ] && run_check
want linux   && build_linux
want android && build_android
want windows && build_windows
want macos   && build_macos

echo
echo "== готово: $DIST =="
find "$DIST" -maxdepth 1 -type f ! -name '*.sha256' -printf '   %f\n' | sort
