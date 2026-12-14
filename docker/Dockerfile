FROM ubuntu:latest

ENV DEBIAN_FRONTEND=noninteractive
ENV NO_AT_BRIDGE=1

RUN apt-get update && apt-get install -y --no-install-recommends \
    clang \
    libblocksruntime-dev \
    libgtk-3-dev \
    xvfb \
    make \
    pkg-config \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /work
