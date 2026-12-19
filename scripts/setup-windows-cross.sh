#!/usr/bin/env bash
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

# Installs what Makefile.windows needs to cross-compile on macOS or Linux, without Docker: the llvm-mingw toolchain
# (clang for x86_64-w64-mingw32) and the MSYS2 ucrt64 packages of the libraries. Everything goes into one folder:
#
#   scripts/setup-windows-cross.sh [folder]     (default: windows-cross in the repository)
#
# A folder which already has a part keeps it.
set -euo pipefail

LLVM_MINGW_VERSION="20261202"
MSYS2_URL="https://repo.msys2.org/mingw/ucrt64"
PACKAGES=(libdispatch libblocksruntime-swift zlib cc-libs libgcc libstdc++ libwinpthread)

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

echo "Windows cross tools are in $dir"
