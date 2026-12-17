#!/usr/bin/env bash
# Runs the tests in the dev container: both GTK backends by default, or one with GTK=3 / GTK=4 in the environment
# (GTK=both is the default).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
GTK="${GTK:-both}"

case "$GTK" in
    both) exec "$SCRIPT_DIR/dev.sh" exec make test-all ;;
    3|4) exec "$SCRIPT_DIR/dev.sh" exec make "GTK=$GTK" clean test ;;
    *) echo "GTK must be 3, 4 or both" >&2; exit 2 ;;
esac
