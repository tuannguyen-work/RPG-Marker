#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 The RPG-Marker Authors. See AUTHORS.
#
# Builds libarchive (BSD-2-Clause) with liblzma from XZ Utils (0BSD) as one static library for iOS.
# The importer uses it to read 7z, RAR, TAR, ISO and LHA archives.
# Usage: ./build.sh [iphonesimulator|iphoneos]
set -euo pipefail

PLATFORM=${1:-iphonesimulator}
HERE=${0:A:h}
CACHE=$HOME/Library/Caches/RPGMarker/archive
PREFIX=$CACHE/install-$PLATFORM

# The exact upstream revisions (also listed in ThirdParty/SOURCES.md).
XZ_REPO=https://github.com/tukaani-project/xz.git
XZ_REVISION=4ff438ec456af147cd881dc2e168c7d555ef5b51            # v5.8.5
LIBARCHIVE_REPO=https://github.com/libarchive/libarchive.git
LIBARCHIVE_REVISION=03036ffa409a2aa1c5bbad35be2202641a040fda    # v3.8.11

fetch() {  # <repository> <revision> <folder>
    if [[ "$(git -C $3 rev-parse HEAD 2>/dev/null)" != $2 ]]; then
        rm -rf $3
        git init -q $3
        git -C $3 fetch -q --depth 1 $1 $2
        git -C $3 checkout -q FETCH_HEAD
    fi
}
mkdir -p $CACHE
fetch $XZ_REPO $XZ_REVISION $CACHE/xz
fetch $LIBARCHIVE_REPO $LIBARCHIVE_REVISION $CACHE/libarchive

IOS=(-G Ninja -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=$PLATFORM -DCMAKE_OSX_ARCHITECTURES=arm64
     -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF
     -DCMAKE_INSTALL_PREFIX=$PREFIX -DCMAKE_FIND_ROOT_PATH=$PREFIX -DCMAKE_MACOSX_BUNDLE=OFF)

cmake -S $CACHE/xz -B $CACHE/build-xz-$PLATFORM $IOS \
    -DXZ_TOOL_XZ=OFF -DXZ_TOOL_XZDEC=OFF -DXZ_TOOL_LZMADEC=OFF -DXZ_TOOL_LZMAINFO=OFF \
    -DXZ_TOOL_SCRIPTS=OFF -DXZ_DOC=OFF -DXZ_NLS=OFF -DBUILD_TESTING=OFF
cmake --build $CACHE/build-xz-$PLATFORM
cmake --install $CACHE/build-xz-$PLATFORM

# Only the reader library, with the compression the iOS SDK offers (zlib, bzip2, iconv, CommonCrypto)
# plus liblzma from above.
cmake -S $CACHE/libarchive -B $CACHE/build-libarchive-$PLATFORM $IOS \
    -DENABLE_TEST=OFF -DENABLE_TAR=OFF -DENABLE_CPIO=OFF -DENABLE_CAT=OFF -DENABLE_UNZIP=OFF \
    -DENABLE_OPENSSL=OFF -DENABLE_MBEDTLS=OFF -DENABLE_NETTLE=OFF -DENABLE_LIBB2=OFF \
    -DENABLE_LZ4=OFF -DENABLE_LZO=OFF -DENABLE_ZSTD=OFF -DENABLE_LIBXML2=OFF -DENABLE_EXPAT=OFF \
    -DENABLE_PCREPOSIX=OFF -DENABLE_PCRE2POSIX=OFF -DENABLE_LIBGCC=OFF -DENABLE_CNG=OFF \
    -DENABLE_ACL=OFF -DENABLE_XATTR=OFF -DENABLE_WERROR=OFF \
    -DENABLE_ZLIB=ON -DENABLE_BZip2=ON -DENABLE_LZMA=ON -DENABLE_ICONV=ON \
    -DLIBLZMA_INCLUDE_DIR=$PREFIX/include -DLIBLZMA_LIBRARY=$PREFIX/lib/liblzma.a
cmake --build $CACHE/build-libarchive-$PLATFORM
cmake --install $CACHE/build-libarchive-$PLATFORM

OUT="$HERE/../Build/$PLATFORM"
mkdir -p "$OUT"
xcrun libtool -static -no_warning_for_no_symbols -o "$OUT/libarchive-all.a" $PREFIX/lib/libarchive.a $PREFIX/lib/liblzma.a
echo "Wrote $OUT/libarchive-all.a"

# The two public headers are committed so Xcode builds without this cache; keep them in step.
mkdir -p "$HERE/include"
cp $PREFIX/include/archive.h $PREFIX/include/archive_entry.h "$HERE/include/"
