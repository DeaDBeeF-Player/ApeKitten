#!/bin/sh
# Finds Objective-C code which compares selectors with == or != (see docs/WINDOWS.md and docs/DEVELOPMENT.md):
# with the GNUstep runtime the selector of one shared object (or DLL) is not the same pointer as the same selector of
# another, so such comparisons silently never match on Linux and Windows. Use sel_isEqual (<objc/runtime.h>).
#
# usage: scripts/check-selector-compare.sh DIR...      (exit 1 when something is found)
# Heuristic (grep): looks for "== @selector", ".action ==", "Selector ==" and friends. Comparisons with nil/NULL are
# fine and not reported.
[ $# -gt 0 ] || { echo "usage: $0 DIR..." >&2; exit 2; }
found=$(grep -rnE --include='*.m' --include='*.mm' --include='*.h' \
    -e '(==|!=)[[:space:]]*@selector' \
    -e '@selector\([^)]*\)[[:space:]]*(==|!=)' \
    -e '([aA]ction|[sS]elector)[[:space:]]*(==|!=)[[:space:]]*[A-Za-z_@(]*[a-zA-Z_]' \
    "$@" | grep -vE '(==|!=)[[:space:]]*(nil|NULL|0|NO|YES)\b' | grep -v 'sel_isEqual')
if [ -n "$found" ]; then
    echo "$found"
    echo "check-selector-compare: selectors compared with == / != (use sel_isEqual)" >&2
    exit 1
fi
