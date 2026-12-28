#!/bin/sh
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.
#
# Writes the linker options which keep the symbols of static libraries out of the exports of libapekitten.dll:
#
#   scripts/windows-excluded-symbols.sh NM OUTPUT LIBRARY.a...        the link then has -Wl,@OUTPUT
#
# --export-all-symbols exports the symbols of ApeKitten, and also those of every static library it is linked with. lld
# leaves out the libraries of the compiler, but not libuuid and libgdiplus, which hold thousands of constants of the
# Windows SDK (IID_IUnknown, PKEY_Title, ...). A list of what is not exported can't miss a symbol of ApeKitten, unlike a
# list of what is.
set -e

if [ $# -lt 3 ]; then
	echo "usage: $0 NM OUTPUT LIBRARY..." >&2
	exit 1
fi
nm=$1
output=$2
shift 2

symbols=$("$nm" --defined-only --extern-only --format=posix "$@")
# "NAME TYPE VALUE SIZE"; the lines "library[member]:" have one word
printf '%s\n' "$symbols" | awk 'NF >= 3 { print "--exclude-symbols=" $1 }' | LC_ALL=C sort -u > "$output.tmp"
if ! [ -s "$output.tmp" ]; then
	echo "$0: no symbols found in $*" >&2
	exit 1
fi
mv "$output.tmp" "$output"
