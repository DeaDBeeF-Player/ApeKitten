#!/usr/bin/env bash
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

# Like swift-test.sh, with the Apple runtime (RUNTIME=apple, runtime-apple/): the examples of swift/examples, including
# the Swift subclasses of Objective-C classes. Its own build directory.
set -euo pipefail

exec "$(dirname "$0")/swift-dev.sh" exec make GTK=3 RUNTIME=apple -j8 BUILD_DIR=build/swift-apple-gtk3 swift-test
