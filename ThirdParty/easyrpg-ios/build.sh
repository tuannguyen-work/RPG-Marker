#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
#
# Builds EasyRPG Player (GPL-3.0-or-later), the RPG Maker 2000/2003 runtime, as one static library
# for iOS. It shares SDL2, pixman, FreeType, libpng, Vorbis and FluidSynth with the XP/VX/VX Ace
# runtime, so run ThirdParty/mkxp-deps first. Usage: ./build.sh [iphonesimulator|iphoneos]
set -euo pipefail

PLATFORM=${1:-iphonesimulator}
HERE=${0:A:h}
CACHE=$HOME/Library/Caches/RPGMarker/easyrpg
PREFIX=$CACHE/install-$PLATFORM
DEPS=$HOME/Library/Caches/RPGMarker/mkxp-deps/build-$PLATFORM

# The exact upstream revisions (also listed in ThirdParty/SOURCES.md).
PLAYER_REPO=https://github.com/EasyRPG/Player.git
PLAYER_REVISION=78328fa29f465315291e161130e6682f69410370        # 0.8.1.1
LIBLCF_REPO=https://github.com/EasyRPG/liblcf.git
LIBLCF_REVISION=92c4450a1bc1acb58bd02bbb99b57e5036919cdf        # 0.8.1
FMT_REPO=https://github.com/fmtlib/fmt.git
FMT_REVISION=40626af88bd7df9a5fb80be7b25ac85b122d6c21           # 11.2.0
SAMPLERATE_REPO=https://github.com/libsndfile/libsamplerate.git
SAMPLERATE_REVISION=c96f5e3de9c4488f4e6c97f59f5245f22fda22f7    # 0.2.2
INIH_REPO=https://github.com/benhoyt/inih.git
INIH_REVISION=26254ee9de7681f8825433415443e7116ff24b98         # r62
MPG123_URL=https://www.mpg123.de/download/mpg123-1.32.10.tar.bz2
MPG123_SHA256=87b2c17fe0c979d3ef38eeceff6362b35b28ac8589fbf1854b5be75c9ab6557c

fetch() {  # <repository> <revision> <folder> [patch…]
    if [[ "$(git -C $3 rev-parse HEAD 2>/dev/null)" != $2 ]]; then
        rm -rf $3
        git init -q $3
        git -C $3 fetch -q --depth 1 $1 $2
        git -C $3 checkout -q FETCH_HEAD
        for patch in ${@:4}; do [[ -s $patch ]] && git -C $3 apply $patch; done
    fi
}
mkdir -p $CACHE
fetch $LIBLCF_REPO $LIBLCF_REVISION $CACHE/liblcf "$HERE/patches/liblcf-iconv.patch"
fetch $PLAYER_REPO $PLAYER_REVISION $CACHE/player "$HERE/patches/player-ios.patch"
fetch $FMT_REPO $FMT_REVISION $CACHE/fmt
fetch $SAMPLERATE_REPO $SAMPLERATE_REVISION $CACHE/libsamplerate
fetch $INIH_REPO $INIH_REVISION $CACHE/inih
if [[ ! -d $CACHE/mpg123 ]]; then
    curl -fsSL -o $CACHE/mpg123.tar.bz2 $MPG123_URL
    echo "$MPG123_SHA256  $CACHE/mpg123.tar.bz2" | shasum -a 256 -c -
    mkdir -p $CACHE/mpg123 && tar -xjf $CACHE/mpg123.tar.bz2 -C $CACHE/mpg123 --strip-components 1
fi

IOS=(-G Ninja -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=$PLATFORM -DCMAKE_OSX_ARCHITECTURES=arm64
     -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF
     -DCMAKE_INSTALL_PREFIX=$PREFIX "-DCMAKE_FIND_ROOT_PATH=$PREFIX;$DEPS" "-DCMAKE_PREFIX_PATH=$PREFIX;$DEPS"
     -DCMAKE_MACOSX_BUNDLE=OFF -DCMAKE_POLICY_VERSION_MINIMUM=3.5)
build() {  # <name> <source folder> [cmake options…]
    cmake -S $2 -B $CACHE/build-$1-$PLATFORM $IOS ${@:3}
    cmake --build $CACHE/build-$1-$PLATFORM
    cmake --install $CACHE/build-$1-$PLATFORM
}

SDK=$(xcrun --sdk $PLATFORM --show-sdk-path)
TARGET=arm64-apple-ios17.0${${PLATFORM:#iphoneos}:+-simulator}

build fmt $CACHE/fmt -DFMT_TEST=OFF -DFMT_DOC=OFF
build libsamplerate $CACHE/libsamplerate -DLIBSAMPLERATE_EXAMPLES=OFF -DBUILD_TESTING=OFF
# The Player looks for libsamplerate with its own find module (target Samplerate::Samplerate); the
# package file libsamplerate installs names its target differently and would be picked up first.
rm -rf $PREFIX/lib/cmake/SampleRate
build mpg123 $CACHE/mpg123/ports/cmake -DBUILD_LIBOUT123=OFF -DBUILD_PROGRAMS=OFF
# inih (the .ini reader liblcf uses) is a single file without a CMake build.
mkdir -p $PREFIX/lib $PREFIX/include
xcrun clang -c $CACHE/inih/ini.c -o $CACHE/inih/ini-$PLATFORM.o -O2 -target $TARGET -isysroot $SDK
xcrun libtool -static -o $PREFIX/lib/libinih.a $CACHE/inih/ini-$PLATFORM.o
cp $CACHE/inih/ini.h $PREFIX/include/
# Text is converted with the system's iconv (liblcf-iconv.patch): the iOS SDK has no ICU headers.
build liblcf $CACHE/liblcf -DLIBLCF_WITH_ICU=OFF -DLIBLCF_WITH_XML=OFF -DLIBLCF_ENABLE_TOOLS=OFF \
    -DLIBLCF_ENABLE_TESTS=OFF -DLIBLCF_UPDATE_MIMEDB=OFF -DLIBLCF_ENABLE_INSTALL=ON

# The Player's code only (an object library): the app starts it through easyrpg_bridge.cpp.
cmake -S $CACHE/player -B $CACHE/build-player-$PLATFORM $IOS \
    -DPLAYER_TARGET_PLATFORM=SDL2 -DPLAYER_ENABLE_TESTS=OFF \
    -DPLAYER_WITH_HARFBUZZ=OFF -DPLAYER_WITH_LHASA=OFF -DPLAYER_WITH_NLOHMANN_JSON=OFF \
    -DPLAYER_WITH_LIBSNDFILE=OFF -DPLAYER_WITH_OPUS=OFF -DPLAYER_WITH_WILDMIDI=OFF \
    -DPLAYER_WITH_FLUIDLITE=OFF -DPLAYER_WITH_XMP=OFF -DPLAYER_WITH_NATIVE_MIDI=OFF \
    -DPLAYER_AUDIO_RESAMPLER=samplerate -DPLAYER_VERSION_APPEND="RPG Deck"
cmake --build $CACHE/build-player-$PLATFORM --target EasyRPG_Player

# The bridge the app calls, compiled with the Player's own flags.
BRIDGE=$CACHE/build-player-$PLATFORM/easyrpg_bridge.o
xcrun clang++ -c "$HERE/easyrpg_bridge.cpp" -o $BRIDGE -std=c++17 -O2 -target $TARGET -isysroot $SDK \
    -DUSE_SDL=2 -I$CACHE/player/src -I$CACHE/build-player-$PLATFORM -I$PREFIX/include -I$DEPS/include -I$DEPS/include/SDL2

# One object with everything in it and only the bridge's functions visible: EasyRPG Player and
# mkxp-z both define Bitmap, Font, Sprite, Window… and would collide in the app otherwise.
OUT="$HERE/../Build/$PLATFORM"
mkdir -p "$OUT"
OBJECTS=($CACHE/build-player-$PLATFORM/CMakeFiles/EasyRPG_Player.dir/**/*.o(N))
xcrun ld -r -arch arm64 -o $CACHE/build-player-$PLATFORM/easyrpg-all.o \
    -exported_symbols_list "$HERE/exported_symbols.txt" \
    $BRIDGE $OBJECTS -all_load $PREFIX/lib/liblcf.a $PREFIX/lib/libinih.a $PREFIX/lib/libfmt.a $PREFIX/lib/libmpg123.a $PREFIX/lib/libsamplerate.a
rm -f "$OUT/libeasyrpg-all.a"
xcrun libtool -static -no_warning_for_no_symbols -o "$OUT/libeasyrpg-all.a" $CACHE/build-player-$PLATFORM/easyrpg-all.o
echo "Wrote $OUT/libeasyrpg-all.a"
