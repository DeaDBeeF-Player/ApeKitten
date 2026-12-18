#!/usr/bin/env bash
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

# Starts a private Xvfb display with a real window manager (openbox), so ApeKitten programs and tests can run with
# real focus, decorations, transient dialogs and WM close. The no-WM Xvfb (:99 in the dev container) is not touched:
# its screenshot baselines depend on the absence of a window manager.
#
#   scripts/xvfb-wm.sh start [-d :98] [-s 1280x900x24]   start Xvfb and openbox, wait until the WM answers, print the display
#   scripts/xvfb-wm.sh stop  [-d :98]                    stop only what "start" started on that display
#   scripts/xvfb-wm.sh status [-d :98]                   print the display if it is running, exit 1 otherwise
#
# Options: -d DISPLAY (default $CR_WM_DISPLAY or :98), -s WxHxD (default 1280x900x24, passed as "-screen 0 ...").
# The pids are recorded in /tmp/xvfb-wm-<display number>.pids. Use it like:
#
#   DISPLAY=$(scripts/xvfb-wm.sh start) make test
#   scripts/xvfb-wm.sh stop
set -euo pipefail

cmd="${1:-start}"
[ $# -gt 0 ] && shift
display="${CR_WM_DISPLAY:-:98}"
screen="1280x900x24"
wm="${CR_WM:-openbox}"

while getopts "d:s:" opt; do
    case "$opt" in
        d) display="$OPTARG" ;;
        s) screen="$OPTARG" ;;
        *) echo "usage: $0 start|stop|status [-d :98] [-s 1280x900x24]" >&2; exit 2 ;;
    esac
done

num="${display#:}"
num="${num%%.*}"
pidfile="/tmp/xvfb-wm-$num.pids"

alive() { kill -0 "$1" 2>/dev/null; }

stop() {
    if [ -f "$pidfile" ]; then
        # the file holds "xvfb <pid>" and "wm <pid>"; stop the WM first
        local pid
        for name in wm xvfb; do
            pid="$(awk -v n="$name" '$1 == n { print $2 }' "$pidfile")"
            if [ -n "$pid" ] && alive "$pid"; then
                kill "$pid" 2>/dev/null || true
                for _ in 1 2 3 4 5 6 7 8 9 10; do alive "$pid" || break; sleep 0.2; done
                alive "$pid" && kill -9 "$pid" 2>/dev/null || true
            fi
        done
        rm -f "$pidfile" "/tmp/.X$num-lock"
    fi
}

case "$cmd" in
    start)
        if [ -f "$pidfile" ]; then
            xpid="$(awk '$1 == "xvfb" { print $2 }' "$pidfile")"
            if [ -n "$xpid" ] && alive "$xpid"; then
                echo "$display"
                exit 0
            fi
            rm -f "$pidfile"
        fi
        if [ -e "/tmp/.X11-unix/X$num" ] && DISPLAY="$display" xdpyinfo >/dev/null 2>&1; then
            echo "display $display is already used by another X server (not started by this script)" >&2
            exit 1
        fi
        Xvfb "$display" -screen 0 "$screen" >/tmp/xvfb-wm-$num.log 2>&1 &
        xpid=$!
        echo "xvfb $xpid" >"$pidfile"
        for _ in $(seq 50); do
            DISPLAY="$display" xdpyinfo >/dev/null 2>&1 && break
            alive "$xpid" || { echo "Xvfb did not start, see /tmp/xvfb-wm-$num.log" >&2; rm -f "$pidfile"; exit 1; }
            sleep 0.1
        done
        DISPLAY="$display" "$wm" >/tmp/xvfb-wm-$num-wm.log 2>&1 &
        echo "wm $!" >>"$pidfile"
        ready=0
        for _ in $(seq 100); do
            if DISPLAY="$display" wmctrl -m >/dev/null 2>&1; then ready=1; break; fi
            sleep 0.1
        done
        if [ "$ready" != 1 ]; then
            echo "the window manager did not become ready on $display, see /tmp/xvfb-wm-$num-wm.log" >&2
            stop
            exit 1
        fi
        echo "$display"
        ;;
    stop)
        stop
        ;;
    status)
        if [ -f "$pidfile" ] && alive "$(awk '$1 == "xvfb" { print $2 }' "$pidfile")"; then
            echo "$display"
        else
            exit 1
        fi
        ;;
    *)
        echo "usage: $0 start|stop|status [-d :98] [-s 1280x900x24]" >&2
        exit 2
        ;;
esac
