#!/usr/bin/env bash
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.

set -euo pipefail

ARCH="$(uname -m)"
if [ "$ARCH" != "aarch64" ] && [ "$ARCH" != "x86_64" ]; then
    echo "Warning: current architecture is '$ARCH'. ApeKitten's objc_msgSend trampoline supports aarch64 and x86_64 only." >&2
fi

echo "Installing ApeKitten build & runtime dependencies via apt..."
sudo apt-get update
sudo apt-get install -y --no-install-recommends \
    clang \
    cmake \
    ninja-build \
    git \
    libblocksruntime-dev \
    libcurl4-openssl-dev \
    ca-certificates \
    libgtk-4-dev \
    libgtk-3-dev \
    gsettings-desktop-schemas \
    zlib1g-dev \
    xvfb \
    openbox \
    wmctrl \
    xdotool \
    x11-utils \
    make \
    pkg-config

# The sanitizer runtime of clang, for make test-pdf-asan and the other *-asan targets: a package of its own in newer
# Ubuntu releases (older ones have it in clang's dependencies)
if apt-cache show libclang-rt-dev > /dev/null 2>&1; then
    sudo apt-get install -y --no-install-recommends libclang-rt-dev
fi

if [ ! -f /usr/local/lib/libdispatch.so ] && [ ! -f /usr/local/lib/libdispatch.a ]; then
    echo "Building swift-corelibs-libdispatch (Apache-2.0) from source..."
    TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "$TMP_DIR"' EXIT
    git clone --depth 1 https://github.com/swiftlang/swift-corelibs-libdispatch.git "$TMP_DIR/libdispatch"
    cmake -S "$TMP_DIR/libdispatch" -B "$TMP_DIR/libdispatch/build" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_C_COMPILER=clang \
        -DCMAKE_CXX_COMPILER=clang++ \
        -DCMAKE_INSTALL_PREFIX=/usr/local \
        -DENABLE_TESTING=OFF \
        -DENABLE_SWIFT=OFF
    cmake --build "$TMP_DIR/libdispatch/build"
    sudo cmake --install "$TMP_DIR/libdispatch/build"
    sudo ldconfig
fi

echo ""
echo "Done! Next steps:"
echo "  make all             # build hello-alert, sine-wave, and image-loader"
echo "  make test            # run regression test suite"
echo "                       # (GTK3 is the default backend, output in build/gtk3/)"
echo "  make GTK=4 all       # the same programs against GTK4 (build/gtk4/), make GTK=4 test for its tests"
echo "  make test-all        # clean build and tests of both GTK backends"
echo "  ./build/gtk3/hello-alert  # run NSAlert example"
echo "  ./build/gtk3/sine-wave    # run interactive sine-wave window"
echo "  ./build/gtk3/image-loader # run Auto Layout + NSURLSession image loader"
