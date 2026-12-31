#!/usr/bin/env bash
#
# Генерация растров иконок и сплэша из фирменных SVG.
#
# Исходники лежат в assets/brand/, результат:
#   - Android: android/app/src/main/res/;
#   - Linux:   linux/runner/resources/ (иконка окна) и assets/brand/ (для
#              .desktop-файла).
# Запускать после правок SVG или если иконки пропали (flutter create
# перезаписывает ic_launcher.png своей стандартной иконкой).
#
# Требуется: rsvg-convert (пакет librsvg).
#
# Использование:
#   tools/build-icons.sh
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BRAND="$ROOT/assets/brand"
RES="$ROOT/android/app/src/main/res"
LINUX_RES="$ROOT/linux/runner/resources"

if ! command -v rsvg-convert >/dev/null 2>&1; then
  echo "!! нужен rsvg-convert (librsvg). Установите: sudo pacman -S librsvg" >&2
  exit 1
fi

# Плотности: суффикс каталога -> размер legacy-иконки -> размер adaptive-слоя.
declare -A LEGACY=( [mdpi]=48 [hdpi]=72 [xhdpi]=96 [xxhdpi]=144 [xxxhdpi]=192 )
declare -A ADAPTIVE=( [mdpi]=108 [hdpi]=162 [xhdpi]=216 [xxhdpi]=324 [xxxhdpi]=432 )

render() {
  # render <svg> <размер> <выходной файл>
  rsvg-convert -w "$2" -h "$2" "$1" -o "$3"
}

echo "== иконки приложения =="
for d in "${!LEGACY[@]}"; do
  size="${LEGACY[$d]}"
  fg="${ADAPTIVE[$d]}"
  mkdir -p "$RES/mipmap-$d"
  # Legacy-иконка (Android 7 и старее, а также резерв): знак на чернильном фоне.
  render "$BRAND/app_icon.svg" "$size" "$RES/mipmap-$d/ic_launcher.png"
  render "$BRAND/app_icon.svg" "$size" "$RES/mipmap-$d/ic_launcher_round.png"
  # Слои adaptive-иконки (Android 8+).
  render "$BRAND/app_icon_foreground.svg" "$fg" "$RES/mipmap-$d/ic_launcher_foreground.png"
  render "$BRAND/app_icon_monochrome.svg" "$fg" "$RES/mipmap-$d/ic_launcher_monochrome.png"
  echo "  mipmap-$d: ${size}px / ${fg}px"
done

# XML адаптивной иконки: фон задаётся цветом @color/ic_launcher_background.
mkdir -p "$RES/mipmap-anydpi-v26"
for name in ic_launcher ic_launcher_round; do
  cat > "$RES/mipmap-anydpi-v26/$name.xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background"/>
    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
    <monochrome android:drawable="@mipmap/ic_launcher_monochrome"/>
</adaptive-icon>
XML
done
echo "  mipmap-anydpi-v26: ic_launcher.xml, ic_launcher_round.xml"

echo "== знак для сплэша =="
mkdir -p "$RES/drawable" "$RES/drawable-night"
render "$BRAND/splash_light.svg" 240 "$RES/drawable/splash_mark.png"
render "$BRAND/splash_dark.svg" 240 "$RES/drawable-night/splash_mark.png"
echo "  drawable/splash_mark.png, drawable-night/splash_mark.png"

echo "== иконка окна для Linux =="
mkdir -p "$LINUX_RES"
render "$BRAND/app_icon.svg" 512 "$LINUX_RES/app_icon.png"
echo "  linux/runner/resources/app_icon.png"

echo "== значки трея =="
TRAY="$ROOT/assets/tray"
mkdir -p "$TRAY"
# Размер 64×64 — с запасом под масштабирование панелью (22–24 px обычно).
render "$BRAND/tray_off.svg" 64 "$TRAY/tray_off.png"
render "$BRAND/tray_on.svg" 64 "$TRAY/tray_on.png"
render "$BRAND/tray_busy.svg" 64 "$TRAY/tray_busy.png"
echo "  assets/tray/tray_{off,on,busy}.png"

echo "== иконка приложения для Windows =="
WIN_RES="$ROOT/windows/runner/resources"
if command -v magick >/dev/null 2>&1 || command -v convert >/dev/null 2>&1; then
  mkdir -p "$WIN_RES"
  tmp_ico="$(mktemp -d)"
  for size in 16 24 32 48 64 128 256; do
    render "$BRAND/app_icon.svg" "$size" "$tmp_ico/icon_$size.png"
  done
  magick "$tmp_ico"/icon_*.png "$WIN_RES/app_icon.ico"
  rm -rf "$tmp_ico"
  echo "  windows/runner/resources/app_icon.ico"
else
  echo "  (пропущено: нужен ImageMagick для .ico)"
fi

echo "== иконка приложения для macOS =="
MACOS_RES="$ROOT/macos/Runner/Assets.xcassets/AppIcon.appiconset"
if command -v magick >/dev/null 2>&1 || command -v convert >/dev/null 2>&1; then
  mkdir -p "$MACOS_RES"
  # Размеры под слоты macOS (как в шаблоне Flutter: app_icon_<px>.png).
  for size in 16 32 64 128 256 512 1024; do
    render "$BRAND/app_icon.svg" "$size" "$MACOS_RES/app_icon_$size.png"
  done
  echo "  macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_*.png"
else
  echo "  (пропущено: нужен ImageMagick)"
fi

echo "== готово =="
