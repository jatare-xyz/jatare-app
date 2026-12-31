#!/usr/bin/env bash
#
# Сборка приложения Jatare под macOS и упаковка в .dmg.
#
# Собирает:
#   1. helper туннеля (native/helper-macos → универсальный jatare-helper,
#      arm64 + x86_64 через lipo);
#   2. Flutter-приложение (flutter build macos --release, universal);
#   3. кладёт helper внутрь .app (Contents/Resources/… рядом с исполняемым
#      файлом — см. macos/Runner/CMakeLists.txt / build phase);
#   4. ad-hoc подписывает (`codesign -s -`) вложенный helper и приложение —
#      без Developer ID, бесплатно (нужно для запуска на Apple Silicon);
#   5. упаковывает .app в `jatare-<версия>-<build>-macos-universal.dmg` и
#      считает .sha256.
#
# Сборка идёт **на macOS** (нужен Xcode Command Line Tools и Go 1.25+).
# Обычно это делает GitHub Actions (macos-раннер); локально — для отладки.
#
# Ad-hoc подпись (Developer ID не требуется): приложение запускается, но
# Gatekeeper покажет предупреждение при первом старте — его снимают вручную
# («Правый клик → Открыть» либо `xattr -dr com.apple.quarantine`). См. страницу
# скачивания на сайте.
#
# Использование:
#   tools/build-macos.sh --version 0.9.0
#   tools/build-macos.sh --version 0.9.0 --build 5
#   tools/build-macos.sh --version 0.9.0 --no-build   # готовый бандл
#
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"

VERSION=""
BUILD=""
DO_BUILD=1
FLUTTER_DIR="${FLUTTER_DIR:-}"

usage() { sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0; }

while [ $# -gt 0 ]; do
  case "$1" in
    --version)  VERSION="${2:-}"; shift 2 ;;
    --build)    BUILD="${2:-}"; shift 2 ;;
    --no-build) DO_BUILD=0; shift ;;
    -h|--help)  usage ;;
    *) echo "!! неизвестный аргумент: $1" >&2; usage ;;
  esac
done

if [ -z "$VERSION" ]; then
  VERSION="$(sed -n 's/^version:[[:space:]]*\([^+[:space:]]*\).*/\1/p' "$ROOT/pubspec.yaml" | head -1)"
fi
if [ -z "$BUILD" ]; then
  BUILD="$(sed -n 's/^version:[[:space:]]*[^+]*+\([0-9]*\).*/\1/p' "$ROOT/pubspec.yaml" | head -1)"
fi
BUILD="${BUILD:-1}"
[ -n "$VERSION" ] || { echo "!! не задана версия (--version)" >&2; exit 1; }

case "$(uname -s)" in
  Darwin) ;;
  *) echo "!! сборка macOS возможна только на macOS (нужен Xcode)" >&2; exit 1 ;;
esac

DIST="$ROOT/dist/$VERSION"
mkdir -p "$DIST"

if [ -n "$FLUTTER_DIR" ]; then
  export PATH="$FLUTTER_DIR/bin:$PATH"
fi

if [ "$DO_BUILD" = 1 ]; then
  echo "== сборка helper туннеля (универсальный) =="
  bash "$HERE/build-helper-macos.sh"

  echo "== flutter build macos --release (universal) =="
  # Символы Dart (--split-debug-info) — для читаемых крэшей в GlitchTip;
  # загружает их sentry_dart_plugin при релизной сборке в CI.
  SYMBOLS="$ROOT/build/symbols/macos"
  mkdir -p "$SYMBOLS"
  ( cd "$ROOT" && flutter build macos --release \
      --arch arm64 --arch x86_64 \
      --split-debug-info="$SYMBOLS" \
      --build-name "$VERSION" --build-number "$BUILD" \
      --dart-define=APP_VERSION="$VERSION" --dart-define=APP_BUILD="$BUILD" \
      --dart-define=SENTRY_DSN="${SENTRY_DSN:-}" )
fi

APP="$ROOT/build/macos/Build/Products/Release/jatare_app.app"
if [ ! -d "$APP" ]; then
  echo "!! не найден собранный .app: $APP" >&2
  exit 1
fi

echo "== укладка helper внутрь .app =="
# Helper кладём рядом с исполняемым файлом приложения (внутри MacOS/), как
# ищет его бэкенд (см. lib/tunnel/macos_helper_backend.dart, _defaultHelperPath).
HELPER_SRC="$ROOT/native/helper-macos/jatare-helper"
if [ ! -f "$HELPER_SRC" ]; then
  # На случай, если универсальный не склеен — берём arm64.
  HELPER_SRC="$ROOT/native/helper-macos/jatare-helper-darwin-arm64"
fi
[ -f "$HELPER_SRC" ] || { echo "!! не найден helper: $HELPER_SRC" >&2; exit 1; }
HELPER_DST="$APP/Contents/MacOS/jatare-helper"
cp "$HELPER_SRC" "$HELPER_DST"
chmod 755 "$HELPER_DST"

echo "== ad-hoc подпись (codesign -s -) =="
# Сначала вложенный helper, затем само приложение. --deep не используем
# (Apple не рекомендует) — подписываем явно, изнутри наружу.
codesign --force --sign - --timestamp=none "$HELPER_DST"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --verbose "$APP" || true

echo "== упаковка в .dmg =="
DMG="$DIST/jatare-${VERSION}-${BUILD}-macos-universal.dmg"
rm -f "$DMG"
# Простой .dmg с приложением и симлинком на /Applications (перетащи и брось).
STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Jatare" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"

# Контрольная сумма.
( cd "$DIST" && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256" )

echo "== готово: $DMG =="
ls -la "$DMG" "$DMG.sha256"
