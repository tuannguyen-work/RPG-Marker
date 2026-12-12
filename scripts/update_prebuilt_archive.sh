#!/bin/bash
# Copies the local device build of the archive reader into ThirdParty/Prebuilt, so CI doesn't compile
# it. Run after changing ThirdParty/archive-ios:
#
#   zsh ThirdParty/archive-ios/build.sh iphoneos && scripts/update_prebuilt_archive.sh
#
# The sources of this binary are listed in ThirdParty/SOURCES.md.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/ThirdParty/Build/iphoneos"
PREBUILT="$ROOT/ThirdParty/Prebuilt/iphoneos"

[ -f "$OUT/libarchive-all.a" ] || { echo "Build it first: zsh ThirdParty/archive-ios/build.sh iphoneos" >&2; exit 1; }
mkdir -p "$PREBUILT"
cp "$OUT/libarchive-all.a" "$PREBUILT/"
"$ROOT/scripts/ci_build_archive.sh" --inputs > "$PREBUILT/.inputs-archive"
du -sh "$PREBUILT/libarchive-all.a"
