#!/bin/sh
# Finds Objective-C code which compares selectors with == or != (see docs/WINDOWS.md and docs/DEVELOPMENT.md):
# with the GNUstep runtime the selector of one shared object (or DLL) is not the same pointer as the same selector of
# another, so such comparisons silently never match on Linux and Windows. Use sel_isEqual (<objc/runtime.h>).
#
# usage: scripts/check-selector-compare.sh DIR...      (exit 1 when something is found, 2 on a usage error)
# Heuristic (grep): looks for "== @selector", "@selector(...) ==", and a variable or property named action, selector,
# commandSelector, ... (anything ending in action/selector, any case) compared with another name. Not reported:
# comparisons with nil/NULL/0/NO/YES, lines which already use sel_isEqual, lines with strcmp/strncmp (a plugin action
# structure, not a selector), comparisons with an upper case constant (GDK_ACTION_COPY) or with a pointer cast, and
# lines which carry the comment
#     // check-selector-compare: ok
# (for a comparison which is known to be fine, with the reason beside it). Directories named
# selector-compare-fixtures (the self-test files of the script, tests/selector-compare-fixtures) are skipped.
[ $# -gt 0 ] || { echo "usage: $0 DIR..." >&2; exit 2; }
found=$(grep -rnE --include='*.m' --include='*.mm' --include='*.h' --exclude-dir=selector-compare-fixtures \
    -e '(==|!=)[[:space:]]*@selector' \
    -e '@selector\([^)]*\)[[:space:]]*(==|!=)' \
    -e '([aA]ction|[sS]elector)[[:space:]]*(==|!=)[[:space:]]*[A-Za-z_@(]*[a-zA-Z_]' \
    "$@" \
    | grep -vE '(==|!=)[[:space:]]*(nil|NULL|0|NO|YES)\b' \
    | grep -vE 'sel_isEqual|strn?cmp|check-selector-compare: ok' \
    | grep -vE '([aA]ction|[sS]elector)[[:space:]]*(==|!=)[[:space:]]*\(?[A-Z][A-Z0-9]*_[A-Z0-9_]+' \
    | grep -vE '(==|!=)[[:space:]]*\([A-Za-z_]+[[:space:]]*\*\)')
if [ -n "$found" ]; then
    echo "$found"
    echo "check-selector-compare: selectors compared with == / != (use sel_isEqual)" >&2
    exit 1
fi
