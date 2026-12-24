#!/usr/bin/env bash
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_ZIP="${1:-$REPO_ROOT/build/ApeKitten-utm.zip}"

mkdir -p "$(dirname "$OUT_ZIP")"
OUT_ZIP_ABS="$(cd "$(dirname "$OUT_ZIP")" && pwd)/$(basename "$OUT_ZIP")"

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

PKG_DIR="$STAGE_DIR/ApeKitten"
mkdir -p "$PKG_DIR"

cp "$REPO_ROOT/README.md" "$PKG_DIR/README.md"
cp "$REPO_ROOT/Makefile" "$PKG_DIR/Makefile"
cp "$REPO_ROOT/scripts/bootstrap-ubuntu.sh" "$PKG_DIR/bootstrap.sh"
chmod +x "$PKG_DIR/bootstrap.sh"

cp -R "$REPO_ROOT/runtime" "$PKG_DIR/runtime"
cp -R "$REPO_ROOT/ApeKitten" "$PKG_DIR/ApeKitten"
cp -R "$REPO_ROOT/examples" "$PKG_DIR/examples"
cp -R "$REPO_ROOT/tests" "$PKG_DIR/tests"
cp -R "$REPO_ROOT/po" "$PKG_DIR/po"
mkdir -p "$PKG_DIR/external/tinytext"
if [ -d "$REPO_ROOT/external/tinytext/src" ]; then
    cp -R "$REPO_ROOT/external/tinytext/src" "$REPO_ROOT/external/tinytext/tools" "$REPO_ROOT/external/tinytext/LICENSE" \
        "$PKG_DIR/external/tinytext/"
fi

find "$PKG_DIR" -name '.DS_Store' -delete

rm -f "$OUT_ZIP_ABS"
(cd "$STAGE_DIR" && zip -rq "$OUT_ZIP_ABS" ApeKitten)

echo "Exported UTM bundle: $OUT_ZIP_ABS"
