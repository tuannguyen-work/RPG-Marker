#!/bin/bash
# Copies the local device build of the 2000/2003 runtime into ThirdParty/Prebuilt, so CI doesn't
# compile it. Run after changing ThirdParty/easyrpg-ios:
#
#   zsh ThirdParty/easyrpg-ios/build.sh iphoneos && scripts/update_prebuilt_easyrpg.sh
#
# The sources of this binary are listed in ThirdParty/SOURCES.md.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/ThirdParty/Build/iphoneos"
PREBUILT="$ROOT/ThirdParty/Prebuilt/iphoneos"

[ -f "$OUT/libeasyrpg-all.a" ] || { echo "Build it first: zsh ThirdParty/easyrpg-ios/build.sh iphoneos" >&2; exit 1; }
mkdir -p "$PREBUILT"
cp "$OUT/libeasyrpg-all.a" "$PREBUILT/"
"$ROOT/scripts/ci_build_easyrpg.sh" --inputs > "$PREBUILT/.inputs-easyrpg"
du -sh "$PREBUILT/libeasyrpg-all.a"
