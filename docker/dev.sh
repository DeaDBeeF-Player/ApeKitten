#!/usr/bin/env bash
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# swift-dev.sh overrides these to use the image with the Swift toolchain
IMAGE_NAME="${IMAGE_NAME:-apekitten}"
CONTAINER_NAME="${CONTAINER_NAME:-apekitten-dev}"
DOCKERFILE="${DOCKERFILE:-$REPO_ROOT/docker/Dockerfile}"
PLATFORM="${PLATFORM:-linux/arm64}"

ensure_image() {
    if ! docker image inspect "$IMAGE_NAME" >/dev/null 2>&1; then
        docker build --platform "$PLATFORM" -t "$IMAGE_NAME" -f "$DOCKERFILE" "$REPO_ROOT"
    fi
}

ensure_running() {
    ensure_image
    local state
    state="$(docker inspect -f '{{.State.Running}}' "$CONTAINER_NAME" 2>/dev/null || echo "missing")"
    if [ "$state" = "true" ]; then
        return 0
    elif [ "$state" = "false" ]; then
        docker start "$CONTAINER_NAME" >/dev/null
    else
        # --init: an init process as PID 1, which reaps finished processes (sleep does not, they stay as <defunct>)
        docker run -d --init \
            --name "$CONTAINER_NAME" \
            --platform "$PLATFORM" \
            -v "$REPO_ROOT:/work" \
            -w /work \
            "$IMAGE_NAME" \
            sleep infinity >/dev/null
    fi
}

cmd="${1:-up}"
case "$cmd" in
    up)
        ensure_running
        echo "Container '$CONTAINER_NAME' is running."
        ;;
    down)
        docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
        echo "Container '$CONTAINER_NAME' stopped and removed."
        ;;
    rebuild)
        docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
        docker build --platform "$PLATFORM" -t "$IMAGE_NAME" -f "$DOCKERFILE" "$REPO_ROOT"
        ensure_running
        echo "Container '$CONTAINER_NAME' rebuilt and running."
        ;;
    exec)
        shift
        ensure_running
        exec docker exec -w /work "$CONTAINER_NAME" "$@"
        ;;
    status)
        docker ps -a --filter "name=^/${CONTAINER_NAME}$"
        ;;
    *)
        echo "Usage: $0 {up|down|rebuild|status|exec <command...>}" >&2
        exit 1
        ;;
esac
