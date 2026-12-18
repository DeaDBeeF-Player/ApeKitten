#!/usr/bin/env bash
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

# Runs the tests in the dev container: both GTK backends by default, or one with GTK=3 / GTK=4 in the environment
# (GTK=both is the default). With WM=1 the suites run a second time under a real window manager (openbox on the
# private display :98, see scripts/xvfb-wm.sh) after the no-WM run.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
GTK="${GTK:-both}"
WM="${WM:-0}"

case "$GTK" in
    both)
        "$SCRIPT_DIR/dev.sh" exec make test-all
        if [ "$WM" = 1 ]; then
            "$SCRIPT_DIR/dev.sh" exec make GTK=3 test-wm
            "$SCRIPT_DIR/dev.sh" exec make GTK=4 test-wm
        fi
        ;;
    3|4)
        "$SCRIPT_DIR/dev.sh" exec make "GTK=$GTK" clean test
        if [ "$WM" = 1 ]; then
            "$SCRIPT_DIR/dev.sh" exec make "GTK=$GTK" test-wm
        fi
        ;;
    *) echo "GTK must be 3, 4 or both" >&2; exit 2 ;;
esac
