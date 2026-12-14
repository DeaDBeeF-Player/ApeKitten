#!/usr/bin/env bash
set -euo pipefail

ARCH="$(uname -m)"
if [ "$ARCH" != "aarch64" ]; then
    echo "Warning: current architecture is '$ARCH'. Criollo's objc_msgSend trampoline currently targets aarch64." >&2
fi

echo "Installing AppKitLinux build & runtime dependencies via apt..."
sudo apt-get update
sudo apt-get install -y --no-install-recommends \
    clang \
    libblocksruntime-dev \
    libcurl4-openssl-dev \
    ca-certificates \
    libgtk-3-dev \
    xvfb \
    make \
    pkg-config

echo ""
echo "Done! Next steps:"
echo "  make all             # build hello-alert and sine-wave"
echo "  make test            # run regression test suite"
echo "  ./build/hello-alert  # run NSAlert example"
echo "  ./build/sine-wave    # run interactive sine-wave window"
