#!/bin/bash
# Provides the archive reader (libarchive with liblzma) for a platform: the committed build in
# ThirdParty/Prebuilt when it was made from the current ThirdParty/archive-ios, otherwise a fresh
# build (about 2 minutes).
#
#   scripts/ci_build_archive.sh [iphoneos|iphonesimulator]
#
# `--inputs` prints the fingerprint of the sources the build depends on.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
fingerprint() {
    (cd "$ROOT/ThirdParty" && LC_ALL=C git ls-files archive-ios | LC_ALL=C xargs shasum -a 256 | shasum -a 256 | cut -d' ' -f1)
}
if [ "${1:-}" = "--inputs" ]; then fingerprint; exit 0; fi

PLATFORM="${1:-iphoneos}"
OUT="$ROOT/ThirdParty/Build/$PLATFORM"
PREBUILT="$ROOT/ThirdParty/Prebuilt/$PLATFORM"
INPUTS=$(fingerprint)
echo "ThirdParty/archive-ios fingerprint: $INPUTS"

if [ -f "$PREBUILT/libarchive-all.a" ] && [ "$(cat "$PREBUILT/.inputs-archive" 2>/dev/null)" = "$INPUTS" ]; then
    echo "Using the committed libarchive build for $PLATFORM (ThirdParty/Prebuilt)."
    mkdir -p "$OUT"
    cp "$PREBUILT/libarchive-all.a" "$OUT/"
    exit 0
fi
echo "ThirdParty/Prebuilt/$PLATFORM has no current libarchive build; building from source."
command -v cmake >/dev/null 2>&1 && command -v ninja >/dev/null 2>&1 || brew install cmake ninja
zsh "$ROOT/ThirdParty/archive-ios/build.sh" "$PLATFORM"
