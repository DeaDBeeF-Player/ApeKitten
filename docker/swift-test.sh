#!/usr/bin/env bash
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

# Builds the runtime and ApeKitten, then the Swift programs of swift/examples, and runs them, in the image with the
# Swift toolchain (docker/Dockerfile.swift). Its own build directory: the objects differ from those of docker/test.sh.
set -euo pipefail

exec "$(dirname "$0")/swift-dev.sh" exec make GTK=3 -j8 BUILD_DIR=build/swift-gtk3 swift-test
