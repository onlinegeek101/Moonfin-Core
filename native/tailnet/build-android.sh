#!/usr/bin/env bash
# Builds libroxytailnet.so for each Android ABI into native/tailnet/out/<abi>/.
# Needs Go (the toolchain in go.mod is fetched automatically) and the Android
# NDK (ANDROID_NDK_HOME, or ANDROID_NDK_LATEST_HOME on GitHub runners).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NDK="${ANDROID_NDK_HOME:-${ANDROID_NDK_LATEST_HOME:-}}"
if [ -z "$NDK" ] || [ ! -d "$NDK" ]; then
  echo "Set ANDROID_NDK_HOME to the Android NDK." >&2
  exit 1
fi
API=24
BIN="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin"
TAGS="$(cat "$HERE/omit-tags.txt")"
# anet (netmon_android.go) links to a net internal; Go 1.23+ refuses that
# unless -checklinkname=0 is passed (see anet's README).
export GOTOOLCHAIN=auto

build() {
  local abi="$1" goarch="$2" cc="$3" goarm="${4:-}"
  echo "Building $abi..."
  mkdir -p "$HERE/out/$abi"
  (
    cd "$HERE"
    CGO_ENABLED=1 GOOS=android GOARCH="$goarch" GOARM="$goarm" CC="$BIN/$cc" \
      go build -buildmode=c-shared -trimpath -tags "$TAGS" \
      -ldflags "-s -w -checklinkname=0 -extldflags=-Wl,-z,max-page-size=16384,-soname,libroxytailnet.so" \
      -o "out/$abi/libroxytailnet.so" .
  )
  rm -f "$HERE/out/$abi/libroxytailnet.h"
  sha256sum "$HERE/out/$abi/libroxytailnet.so"
}

build arm64-v8a arm64 "aarch64-linux-android${API}-clang"
build armeabi-v7a arm "armv7a-linux-androideabi${API}-clang" 7
build x86_64 amd64 "x86_64-linux-android${API}-clang"
