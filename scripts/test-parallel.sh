#!/usr/bin/env bash
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

# Runs every suite of the test program in a process of its own, several at once, each of these workers with an Xvfb
# display of its own (most of the time of the tests is waiting, for a window or a frame). `make test` uses it.
#
#   scripts/test-parallel.sh JOBS PROGRAM
#
# The output of a suite is printed when it has ended, under its name and time. At the end is one summary of all, in the
# form of the test program ("Summary: P/T tests passed"); a suite which did not come to its end (a crash, exit()) is
# printed as "[FAIL] suite_NAME" and counts as one failed test. Exit status 0 when nothing failed.
#
# The suites which took longest in the last run start first (PROGRAM.times), so that none of them is left at the end.
set -u

if [ "${1:-}" = --worker ]; then
    # inside xvfb-run: takes suites until there are none
    dir=$2 program=$3
    while read -r suite; do
        # (not mkdir: the one of the Rust coreutils can succeed for two processes at once, and the suite ran twice)
        (set -C; : >"$dir/$suite.taken") 2>/dev/null || continue
        start=$(date +%s%N)
        "$program" --suite="$suite" >"$dir/$suite.log" 2>&1 </dev/null
        status=$?
        ms=$((($(date +%s%N) - start) / 1000000))
        echo "$status $ms" >"$dir/$suite.status"
        {
            flock 9
            echo "=== suite $suite: $((ms / 1000)).$(printf %03d $((ms % 1000))) s"
            grep -a -v -E '^(Summary|Passed|Skipped on this backend): |^$' "$dir/$suite.log"
        } 9>"$dir/lock"
    done <"$dir/order"
    exit 0
fi

if [ $# -ne 2 ] || ! [ "$1" -gt 0 ] 2>/dev/null; then
    echo "usage: $0 JOBS PROGRAM" >&2
    exit 2
fi
jobs=$1 program=$2 times=$2.times
suites=$("$program" --list-suites) || exit 2

dir=$(mktemp -d "${TMPDIR:-/tmp}/apekitten-suites-XXXXXX") || exit 2
trap 'rm -rf "$dir"' EXIT
trap 'kill $(jobs -p) 2>/dev/null; exit 130' INT TERM

# longest first; a suite without a time (a new one) before them
for suite in $suites; do
    ms=$(awk -v s="$suite" '$1 == s { print $2 }' "$times" 2>/dev/null)
    echo "${ms:-999999} $suite"
done | sort -s -n -r -k1,1 | cut -d' ' -f2 >"$dir/order"

for ((i = 0; i < jobs; i++)); do
    # (-a takes the next free number, also when another one was quicker; the start only keeps the workers apart)
    xvfb-run -n $((100 + 10 * i)) -a "$0" --worker "$dir" "$program" &
done
wait

passed=0 total=0 failed=0
: >"$dir/times"
for suite in $suites; do
    status=none ms=0
    [ -f "$dir/$suite.status" ] && read -r status ms <"$dir/$suite.status"
    log=$dir/$suite.log
    [ -f "$log" ] || : >"$log"
    counts=$(sed -n 's|^Summary: \([0-9]*\)/\([0-9]*\) tests passed.*|\1 \2|p' "$log")
    bad=$(grep -a -c -E '^\[(FAIL|XPASS|STALE)\] ' "$log")
    if [ -n "$counts" ]; then
        passed=$((passed + ${counts% *}))
        total=$((total + ${counts#* }))
    fi
    if [ -z "$counts" ] || { [ "$status" != 0 ] && [ "$bad" = 0 ]; }; then
        # its tests are printed as far as they came
        echo "[FAIL] suite_$suite (exit status $status)"
        [ -n "$counts" ] || passed=$((passed + $(grep -a -c '^\[PASS\] ' "$log")))
        [ -n "$counts" ] || total=$((total + $(grep -a -c -E '^\[(PASS|FAIL|XFAIL|XPASS)\] ' "$log")))
        total=$((total + 1))
        bad=$((bad + 1))
    fi
    failed=$((failed + bad))
    echo "$suite $ms" >>"$dir/times"
done
cp "$dir/times" "$times"

skipped=$(cat "$dir"/*.log | grep -a -c '^\[SKIP\] ')
expected=$(cat "$dir"/*.log | grep -a -c '^\[XFAIL\] ')
echo
echo "Summary: $passed/$total tests passed"
echo "Passed: $passed, failed: $failed, expected failures: $expected, skipped: $skipped"
[ "$failed" = 0 ]
