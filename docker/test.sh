#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMAGE_NAME="appkit-linux"

if ! docker image inspect "$IMAGE_NAME" >/dev/null 2>&1; then
    docker build --platform linux/arm64 -t "$IMAGE_NAME" -f "$REPO_ROOT/docker/Dockerfile" "$REPO_ROOT"
fi

docker run --rm --platform linux/arm64 \
    -v "$REPO_ROOT:/work" \
    -w /work \
    "$IMAGE_NAME" \
    make clean test
