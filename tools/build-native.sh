#!/usr/bin/env bash
#
# Сборка нативной библиотеки libwg-go.so для Android.
#
# Собирает ядро amneziawg-go (c-shared) для каждой поддерживаемой ABI и
# раскладывает .so в android/app/src/main/jniLibs/<abi>/. Gradle просто
# упаковывает их в APK — CMake не нужен.
#
# Требуется: Go (патченный CLOCK_BOOTTIME, см. tools/README), Android NDK.
#
# Использование:
#   tools/build-native.sh
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LIBWG="$ROOT/native/libwg-go"
JNILIBS="$ROOT/android/app/src/main/jniLibs"

GO_BIN="${GO_BIN:-/mnt/Storage/toolchain/go/go/bin/go}"
NDK="${ANDROID_NDK_HOME:-/mnt/Storage/Android/Sdk/ndk/28.2.13676358}"
MIN_SDK=24

# ABI -> GOARCH
declare -A GOARCH=( [arm64-v8a]=arm64 [x86_64]=amd64 )
# ABI -> clang target triple
declare -A TRIPLE=(
  [arm64-v8a]=aarch64-linux-android
  [x86_64]=x86_64-linux-android
)

TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/linux-x86_64"
if [[ ! -d "$TOOLCHAIN" ]]; then
  echo "!! NDK toolchain не найден: $TOOLCHAIN" >&2
  exit 1
fi

export GOPATH="${GOPATH:-/mnt/Storage/toolchain/gopath}"
export GOMODCACHE="$GOPATH/pkg/mod"
export GOFLAGS="-mod=mod"

cd "$LIBWG"

for abi in "${!GOARCH[@]}"; do
  arch="${GOARCH[$abi]}"
  triple="${TRIPLE[$abi]}"
  cc="$TOOLCHAIN/bin/${triple}${MIN_SDK}-clang"
  if [[ ! -x "$cc" ]]; then
    echo "!! компилятор не найден: $cc" >&2
    exit 1
  fi

  out="$JNILIBS/$abi"
  mkdir -p "$out"

  echo "== сборка $abi ($arch) =="
  CGO_ENABLED=1 \
  GOOS=android \
  GOARCH="$arch" \
  CC="$cc" \
  "$GO_BIN" build \
    -buildmode=c-shared \
    -trimpath \
    -buildvcs=false \
    -ldflags="-s -w -X github.com/amnezia-vpn/amneziawg-go/v3/ipc.socketDirectory=/data/data/xyz.jatare.app/cache/amneziawg" \
    -o "$out/libwg-go.so" \
    .
done

echo "== готово =="
ls -la "$JNILIBS"/*/libwg-go.so
