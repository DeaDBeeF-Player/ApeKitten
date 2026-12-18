#!/usr/bin/env bash
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

# HiDPI check of the sample apps: runs each one under GDK_SCALE=1 and GDK_SCALE=2 on a private Xvfb display with
# openbox (scripts/xvfb-wm.sh; the screen is 2560x1600 so that a window of 1280x800 points fits at scale 2) and asserts
#   - the window of the app has the same size in points at scale 2 as at scale 1: its client size in device pixels is
#     exactly twice as big (layout works in points, GTK does the scaling),
#   - the app ends with status 0 on SIGTERM and prints no CRITICAL or segmentation fault,
# then runs the suite "hidpi" of the test program (scale 2 child processes, the pixels of handler images, drag
# icons, hairlines, text widths). Not part of `make test`/`make test-all` (it starts its own display and takes about
# half a minute): `make test-hidpi` (GTK3) or `make GTK=4 test-hidpi`.
#
#   scripts/test-hidpi.sh [BUILD_DIR]       BUILD_DIR defaults to build/gtk3
#
# CR_HIDPI_DISPLAY (default :97) is the display used; it must not be one of the no-WM ones. Exit status 0 when all passed.
set -uo pipefail

cd "$(dirname "$0")/.."
build="${1:-build/gtk3}"
display="${CR_HIDPI_DISPLAY:-:97}"
apps="hello-alert sine-wave image-loader kitchen-sink"
fail=0

started=0
cleanup() {
    [ "$started" = 1 ] && scripts/xvfb-wm.sh stop -d "$display" >/dev/null 2>&1
}
trap cleanup EXIT

scripts/xvfb-wm.sh start -d "$display" -s 2560x1600x24 >/dev/null || { echo "cannot start the display $display" >&2; exit 1; }
started=1
export DISPLAY="$display" NO_AT_BRIDGE=1 GSK_RENDERER=cairo GDK_BACKEND=x11
home="$(mktemp -d /tmp/hidpi-test-home.XXXXXX)"
export HOME="$home"
trap 'cleanup; rm -rf "$home"' EXIT

# The client size ("WxH") of the biggest window of the process, once it has stopped changing; empty if none appeared
window_size() {
    local pid="$1" last="" now="" stable=0
    for _ in $(seq 100); do
        now=""
        local best=0 wid w h
        for wid in $(wmctrl -lp 2>/dev/null | awk -v p="$pid" '$3 == p { print $1 }'); do
            w="$(xwininfo -id "$wid" 2>/dev/null | awk '/Width:/ { print $2 }')"
            h="$(xwininfo -id "$wid" 2>/dev/null | awk '/Height:/ { print $2 }')"
            if [ -n "$w" ] && [ -n "$h" ] && [ $((w * h)) -gt "$best" ]; then best=$((w * h)); now="${w}x${h}"; fi
        done
        if [ -n "$now" ] && [ "$now" = "$last" ]; then
            stable=$((stable + 1))
            [ "$stable" -ge 5 ] && { echo "$now"; return 0; }
        else
            stable=0
        fi
        last="$now"
        sleep 0.1
    done
    echo "$now"
}

# run_app APP SCALE: prints the window size, sets $status of the SIGTERM and checks the log
run_app() {
    local app="$1" scale="$2" pid size log
    log="$home/$app-$scale.log"
    GDK_SCALE="$scale" "$build/$app" >"$log" 2>&1 &
    pid=$!
    size="$(window_size "$pid")"
    kill -TERM "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
    local rc=$?
    if [ "$rc" != 0 ]; then echo "FAIL $app GDK_SCALE=$scale: exit status $rc on SIGTERM (log $log)" >&2; fail=1; cp "$log" "/tmp/hidpi-$app-$scale.log"; fi
    if grep -qE "CRITICAL|Segmentation|runtime error" "$log"; then echo "FAIL $app GDK_SCALE=$scale: warnings in the log:" >&2; grep -E "CRITICAL|Segmentation|runtime error" "$log" | head -3 >&2; fail=1; fi
    echo "$size"
}

for app in $apps; do
    if [ ! -x "$build/$app" ]; then echo "FAIL $app: $build/$app is not built" >&2; fail=1; continue; fi
    one="$(run_app "$app" 1)"
    two="$(run_app "$app" 2)"
    if [ -z "$one" ] || [ -z "$two" ]; then
        echo "FAIL $app: no window (scale 1: '$one', scale 2: '$two')" >&2; fail=1; continue
    fi
    w1="${one%x*}"; h1="${one#*x}"; w2="${two%x*}"; h2="${two#*x}"
    if [ "$w2" -eq $((w1 * 2)) ] && [ "$h2" -eq $((h1 * 2)) ]; then
        echo "ok   $app: $one at scale 1, $two at scale 2"
    else
        echo "FAIL $app: window $one at scale 1 but $two at scale 2 (expected $((w1 * 2))x$((h1 * 2)))" >&2; fail=1
    fi
done

if [ -x "$build/apekitten-tests" ]; then
    "$build/apekitten-tests" --suite=hidpi 2>&1 | grep -E "^\[FAIL\]|^Summary|FAIL " || true
    "$build/apekitten-tests" --suite=hidpi >/dev/null 2>&1 || { echo "FAIL suite hidpi" >&2; fail=1; }
else
    echo "FAIL $build/apekitten-tests is not built" >&2; fail=1
fi

[ "$fail" = 0 ] && echo "test-hidpi: all passed" || echo "test-hidpi: FAILED" >&2
exit "$fail"
