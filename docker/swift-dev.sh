#!/usr/bin/env bash
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

# dev.sh for the image with the Swift toolchain (docker/Dockerfile.swift): same commands (up, down, rebuild, status,
# exec <command...>), its own image and container.
set -euo pipefail

export IMAGE_NAME=apekitten-swift
export CONTAINER_NAME=apekitten-swift-dev
export DOCKERFILE="$(cd "$(dirname "$0")" && pwd)/Dockerfile.swift"
exec "$(dirname "$0")/dev.sh" "$@"
