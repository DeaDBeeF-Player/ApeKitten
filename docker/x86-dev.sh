#!/usr/bin/env bash
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

# dev.sh for x86_64 (the same Dockerfile as linux/amd64, emulated on an arm64 host: slow): same commands (up, down,
# rebuild, status, exec <command...>), its own image and container. Use a build directory of its own, for example
# `docker/x86-dev.sh exec make GTK=3 BUILD_DIR=build/x86_64-gtk3 test`: build/gtk3 holds the objects of the other
# architecture.
set -euo pipefail

export IMAGE_NAME=apekitten-x86_64
export CONTAINER_NAME=apekitten-x86_64-dev
export PLATFORM=linux/amd64
exec "$(dirname "$0")/dev.sh" "$@"
