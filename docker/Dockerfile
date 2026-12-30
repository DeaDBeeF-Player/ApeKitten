FROM ubuntu:26.04

ENV DEBIAN_FRONTEND=noninteractive
ENV NO_AT_BRIDGE=1
ENV GSK_RENDERER=cairo

RUN apt-get update && apt-get install -y --no-install-recommends \
    clang \
    libclang-rt-dev \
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
    scrot \
    openbox \
    wmctrl \
    xdotool \
    x11-utils \
    make \
    pkg-config \
    locales \
    && rm -rf /var/lib/apt/lists/*

# A locale with a decimal comma, for the tests of reading and writing numbers. Programs still start in the locale "C".
RUN localedef -i de_DE -f UTF-8 de_DE.UTF-8

# Build Apache-2.0 swift-corelibs-libdispatch from source
RUN git clone --depth 1 --branch swift-6.4.4-RELEASE \
        https://github.com/swiftlang/swift-corelibs-libdispatch.git /tmp/libdispatch \
    && cmake -S /tmp/libdispatch -B /tmp/libdispatch/build -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_C_COMPILER=clang \
        -DCMAKE_CXX_COMPILER=clang++ \
        -DCMAKE_INSTALL_PREFIX=/usr/local \
        -DENABLE_TESTING=OFF \
        -DENABLE_SWIFT=OFF \
    && cmake --build /tmp/libdispatch/build \
    && cmake --install /tmp/libdispatch/build \
    && ldconfig \
    && rm -rf /tmp/libdispatch

WORKDIR /work
