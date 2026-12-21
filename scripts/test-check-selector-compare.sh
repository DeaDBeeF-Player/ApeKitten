#!/bin/sh
# Self-test of scripts/check-selector-compare.sh: tests/selector-compare-fixtures/good.m has no hit (exit 0, no
# output), bad.m has exactly BAD_LINES hits (exit 1), no argument is a usage error (exit 2).
# usage: scripts/test-check-selector-compare.sh
# Copyright (C) 2026 Oleksiy Yakovenko. Licensed under the MIT license, see the LICENSE file in the root of this repository.
BAD_LINES=5
dir=$(cd "$(dirname "$0")/.." && pwd)
check="$dir/scripts/check-selector-compare.sh"
fx="$dir/tests/selector-compare-fixtures"
fail=0

out=$("$check" "$fx/good.m" 2>&1); rc=$?
if [ $rc -ne 0 ] || [ -n "$out" ]; then echo "FAIL: good.m: exit $rc, output:"; echo "$out"; fail=1; fi

out=$("$check" "$fx/bad.m" 2>/dev/null); rc=$?
n=$(printf '%s\n' "$out" | grep -c '@selector\|action\|Selector')
if [ $rc -ne 1 ] || [ "$n" -ne $BAD_LINES ]; then echo "FAIL: bad.m: exit $rc, $n hits (expected 1, $BAD_LINES):"; echo "$out"; fail=1; fi

"$check" >/dev/null 2>&1; rc=$?
if [ $rc -ne 2 ]; then echo "FAIL: no argument: exit $rc (expected 2)"; fail=1; fi

[ $fail -eq 0 ] && echo "check-selector-compare self-test: ok"
exit $fail
