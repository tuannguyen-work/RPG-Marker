#!/bin/bash
# Provides the RPG Maker 2000/2003 runtime (EasyRPG Player) for a platform: the committed build in
# ThirdParty/Prebuilt when it was made from the current ThirdParty/easyrpg-ios, otherwise a fresh
# build (about 5 minutes; it needs the libraries built by ThirdParty/mkxp-deps).
#
#   scripts/ci_build_easyrpg.sh [iphoneos|iphonesimulator]
#
# `--inputs` prints the fingerprint of the sources the build depends on.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fingerprint() {
    (cd "$ROOT/ThirdParty" && LC_ALL=C git ls-files easyrpg-ios | LC_ALL=C xargs shasum -a 256 | shasum -a 256 | cut -d' ' -f1)
}
if [ "${1:-}" = "--inputs" ]; then fingerprint; exit 0; fi

PLATFORM="${1:-iphoneos}"
OUT="$ROOT/ThirdParty/Build/$PLATFORM"
PREBUILT="$ROOT/ThirdParty/Prebuilt/$PLATFORM"
INPUTS=$(fingerprint)
echo "ThirdParty/easyrpg-ios fingerprint: $INPUTS"

if [ -f "$PREBUILT/libeasyrpg-all.a" ] && [ "$(cat "$PREBUILT/.inputs-easyrpg" 2>/dev/null)" = "$INPUTS" ]; then
    echo "Using the committed EasyRPG Player build for $PLATFORM (ThirdParty/Prebuilt)."
    mkdir -p "$OUT"
    cp "$PREBUILT/libeasyrpg-all.a" "$OUT/"
    exit 0
fi
echo "ThirdParty/Prebuilt/$PLATFORM has no current EasyRPG Player build; building from source."
if [ ! -f "$HOME/Library/Caches/RPGMarker/mkxp-deps/build-$PLATFORM/lib/libSDL2.a" ]; then
    echo "The shared libraries are missing: build them first (make -C ThirdParty/mkxp-deps everything PLATFORM=$PLATFORM)." >&2
    exit 1
fi
command -v cmake >/dev/null 2>&1 && command -v ninja >/dev/null 2>&1 || brew install cmake ninja
zsh "$ROOT/ThirdParty/easyrpg-ios/build.sh" "$PLATFORM"
