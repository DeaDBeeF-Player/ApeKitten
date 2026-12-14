# Linux / Docker Build Environment

## Target Environment

- Base image: `ubuntu:latest` (Ubuntu 26.04.1 LTS)
- Architecture: `linux/arm64` (`aarch64`)
- Compiler: `clang` 21.1.8 (no `gobjc` / GPL runtime)

## Building & Running

```sh
docker build --platform linux/arm64 -t appkit-linux -f docker/Dockerfile .
docker run --rm --platform linux/arm64 -v "$PWD:/work" -w /work appkit-linux make clean run
```

## Regression Test Suite

Run all unit tests (`tests/`) and the `hello-alert` smoke test inside the `aarch64` container:

```sh
./docker/test.sh
```

## Key Toolchain Notes

- Clang on Linux requires `-fobjc-runtime=gnustep-2.0` to accept `-fobjc-arc`.
- `runtime/` provides ARC-compatible `<objc/objc.h>` and `<objc/runtime.h>` headers plus a minimal `gnustep-2.0` ABI runtime (`objc_runtime.c` + `objc_msgSend_aarch64.S`).
- Under `-fobjc-runtime=gnustep-2.0` on 64-bit, Clang emits:
  - `NSConstantString` static structs for string literals longer than 8 bytes.
  - Tagged small-object pointers (tag `4`, 7-bit packed ASCII) for short string literals (`<= 8` ASCII chars, e.g., `@"OK"`), handled by `_NSTinyString` in `Criollo/Foundation/Foundation.m`.
- Available in Ubuntu apt when needed: `libgtk-3-dev` (3.24.52), `libblocksruntime-dev`, `cmake`, `ninja-build`, `git`.
- Not in Ubuntu apt (build from source if needed): `swift-corelibs-libdispatch` (Apache-2.0).
