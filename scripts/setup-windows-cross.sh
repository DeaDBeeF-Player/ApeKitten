#!/usr/bin/env bash
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

# Installs what Makefile.windows needs to cross-compile on macOS or Linux, without Docker: the llvm-mingw toolchain
# (clang for x86_64-w64-mingw32) and the MSYS2 ucrt64 packages of the libraries, and on macOS the Wine which runs the
# tests (the x86_64 "Wine Devel" application of Gcenx/macOS_Wine_builds, WINE_VERSION below, checked against its
# SHA-256; Rosetta runs it on Apple silicon), unpacked into wine-<version>/root, where Makefile.windows looks for it;
# its prefix is made on the first test run.
# On Linux the tests run with the installed wine. Everything goes into one folder, nothing is installed elsewhere:
#
#   scripts/setup-windows-cross.sh [--no-wine] [folder]     (default folder: windows-cross in the repository)
#
# --no-wine: leave out the Wine (the installed one, or WINE=..., runs the tests). A folder which already has a part
# keeps it.
set -euo pipefail

LLVM_MINGW_VERSION="20261202"
MSYS2_URL="https://repo.msys2.org/mingw/ucrt64"
PACKAGES=(libdispatch libblocksruntime-swift zlib cc-libs libgcc libstdc++ libwinpthread)
# The version is part of the folder name, which Makefile.windows names too: change both together
WINE_VERSION="11.23"
WINE_URL="https://github.com/Gcenx/macOS_Wine_builds/releases/download/$WINE_VERSION/wine-devel-$WINE_VERSION-macos-x64.tar.xz"
WINE_SHA256="65b8b5c9a3efce2c9048e3f1210d2e16800266fd641b4ed608a74332fad23a40"

wine=1
if [ "${1:-}" = "--no-wine" ]; then
    wine=0
    shift
fi
case "${1:-}" in
    -h | --help)
        sed -n '5,15p' "$0" | sed 's/^# \{0,1\}//'
        exit 0
        ;;
    -*)
        echo "unknown option: $1" >&2
        exit 1
        ;;
esac

repo="$(cd "$(dirname "$0")/.." && pwd)"
dir="${1:-$repo/windows-cross}"
mkdir -p "$dir/dl"

if [ ! -x "$dir/llvm-mingw/bin/x86_64-w64-mingw32-clang" ]; then
    case "$(uname -s)-$(uname -m)" in
        Darwin-*) host="macos-universal" ;;
        Linux-x86_64) host="ubuntu-22.04-x86_64" ;;
        Linux-aarch64) host="ubuntu-22.04-aarch64" ;;
        *) echo "no llvm-mingw build for this host" >&2; exit 1 ;;
    esac
    name="llvm-mingw-$LLVM_MINGW_VERSION-ucrt-$host"
    curl -fL -o "$dir/dl/llvm-mingw.tar.xz" \
        "https://github.com/mstorsjo/llvm-mingw/releases/download/$LLVM_MINGW_VERSION/$name.tar.xz"
    mkdir -p "$dir/llvm-mingw"
    tar -xf "$dir/dl/llvm-mingw.tar.xz" -C "$dir/llvm-mingw" --strip-components=1
fi

if [ ! -f "$dir/sysroot/ucrt64/lib/libdispatch.dll.a" ]; then
    curl -fsSL -o "$dir/dl/ucrt64.db" "$MSYS2_URL/ucrt64.db"
    rm -rf "$dir/dl/db"
    mkdir -p "$dir/dl/db" "$dir/sysroot"
    tar -xf "$dir/dl/ucrt64.db" -C "$dir/dl/db"
    for package in "${PACKAGES[@]}"; do
        full="mingw-w64-ucrt-x86_64-$package"
        desc="$(grep -l -x "$full" "$dir/dl/db/$full"-*/desc | head -n 1)"
        file="$(awk 'previous == "%FILENAME%" { print; exit } { previous = $0 }' "$desc")"
        [ -f "$dir/dl/$file" ] || curl -fL -o "$dir/dl/$file" "$MSYS2_URL/$file"
        tar -xf "$dir/dl/$file" -C "$dir/sysroot" \
            --exclude=.BUILDINFO --exclude=.MTREE --exclude=.PKGINFO --exclude=.INSTALL
    done
fi

wine_dir="$dir/wine-$WINE_VERSION"
if [ "$wine" = 1 ] && [ "$(uname -s)" = Darwin ] && [ ! -d "$wine_dir/root" ]; then
    mkdir -p "$wine_dir/download"
    archive="$wine_dir/download/wine.tar.xz"
    if [ ! -f "$archive" ]; then
        curl -fL -o "$archive.part" "$WINE_URL"
        mv "$archive.part" "$archive"
    fi
    sum="$(shasum -a 256 "$archive" | cut -d ' ' -f 1)"
    if [ "$sum" != "$WINE_SHA256" ]; then
        echo "the Wine archive $archive has the SHA-256 $sum, not $WINE_SHA256" >&2
        rm -f "$archive"
        exit 1
    fi
    # (unpacked beside root first: an interrupted run leaves no root that looks complete)
    rm -rf "$wine_dir/root.part"
    mkdir -p "$wine_dir/root.part"
    tar -xf "$archive" -C "$wine_dir/root.part"
    mv "$wine_dir/root.part" "$wine_dir/root"
    # the empty home of the tests (Makefile.windows: WINE_HOME)
    mkdir -p "$wine_dir/home"
fi

echo "Windows cross tools are in $dir"
if [ -d "$wine_dir/root" ]; then
    echo "The tests run with the Wine in $wine_dir"
else
    echo "The tests run with the installed wine (WINE=... and WINEPREFIX=... choose another one)"
fi
