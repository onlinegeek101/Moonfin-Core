#!/usr/bin/env bash
# Builds the plugin zip for Jellyfin 10.11 (default) or 12 (JELLYFIN_TARGET=12),
# with the Android client libraries from native/tailnet/out if they're built.
# Install: unzip into <jellyfin config>/plugins/TailscaleAccess_0.1.0.0/ and
# restart Jellyfin.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="${JELLYFIN_TARGET:-10.11}"
OUT="$HERE/dist/jf$TARGET"
rm -rf "$OUT" && mkdir -p "$OUT"
dotnet publish "$HERE/Jellyfin.Plugin.TailscaleAccess.csproj" -c Release \
  -p:JellyfinTarget="$TARGET" -o "$OUT/build"
mkdir -p "$OUT/plugin"
cp "$OUT/build/Jellyfin.Plugin.TailscaleAccess.dll" "$OUT/plugin/"
if [ "$TARGET" = "12" ]; then
  sed 's/"targetAbi": "10.11.0.0"/"targetAbi": "12.0.0.0"/' "$HERE/meta.json" > "$OUT/plugin/meta.json"
else
  cp "$HERE/meta.json" "$OUT/plugin/"
fi
LIBS="$HERE/../../native/tailnet/out"
if [ -d "$LIBS" ]; then
  for abi in arm64-v8a armeabi-v7a x86_64; do
    if [ -f "$LIBS/$abi/libroxytailnet.so" ]; then
      mkdir -p "$OUT/plugin/clients/$abi"
      cp "$LIBS/$abi/libroxytailnet.so" "$OUT/plugin/clients/$abi/"
    fi
  done
fi
(cd "$OUT/plugin" && zip -qr "$HERE/dist/TailscaleAccess-jf$TARGET.zip" .)
echo "Built $HERE/dist/TailscaleAccess-jf$TARGET.zip"
