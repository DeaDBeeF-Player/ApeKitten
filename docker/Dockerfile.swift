# The Swift toolchain (swift:latest, the same Ubuntu release as ubuntu:latest) plus what ApeKitten needs, for the
# Swift interop (swift/). The toolchain's libdispatch and libBlocksRuntime are used instead of building them, so that
# the program has only one libdispatch.
FROM swift:latest

ENV DEBIAN_FRONTEND=noninteractive
ENV NO_AT_BRIDGE=1
ENV GSK_RENDERER=cairo

RUN apt-get update && apt-get install -y --no-install-recommends \
    libcurl4-openssl-dev \
    libgtk-3-dev \
    libgtk-4-dev \
    zlib1g-dev \
    xvfb \
    scrot \
    xdotool \
    make \
    pkg-config \
    && rm -rf /var/lib/apt/lists/*

# The Makefile looks for libdispatch and Blocks in $(PREFIX) (/usr/local)
RUN mkdir -p /usr/local/include /usr/local/lib \
    && ln -s /usr/lib/swift/dispatch /usr/local/include/dispatch \
    && ln -s /usr/lib/swift/os /usr/local/include/os \
    && ln -s /usr/lib/swift/Block/Block.h /usr/local/include/Block.h \
    && ln -s /usr/lib/swift/linux/libdispatch.so /usr/local/lib/libdispatch.so \
    && ln -s /usr/lib/swift/linux/libBlocksRuntime.so /usr/local/lib/libBlocksRuntime.so

WORKDIR /work
