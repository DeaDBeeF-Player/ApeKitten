# AGENTS.md

## Project Overview

**ApeKitten** is an experiment in compiling and running macOS Objective-C (ARC + Foundation + AppKit) applications natively on Linux, using a GTK4-backed AppKit implementation and a Linux-compatible Foundation layer.

## Repository Layout

- `runtime/` — Objective-C runtime headers (`objc/`) and minimal runtime/ARC stubs
- `ApeKitten/` — Cocoa-compatible framework umbrella (`-IApeKitten`):
  - `ApeKitten/Foundation/` — Foundation headers and implementation/stubs (`#import <Foundation/Foundation.h>`)
  - `ApeKitten/AppKit/` — AppKit headers and implementation/stubs (`#import <AppKit/AppKit.h>`)
- `examples/` — Minimal Objective-C test applications (starting with `examples/hello-alert/main.m`)
- `tests/` — Regression test suite (`make test` / `./docker/test.sh`)
- `docker/` — Dockerfiles and scripts for building and testing on Linux (`ubuntu:latest`, `aarch64`)
- `docs/` — Project documentation (tracked in git)
- `docs/plans/` — Local plans, backlogs, and bug notes (gitignored)

## Licensing Policy

- **No GPL or LGPL code/dependencies** for the Objective-C runtime, Foundation, AppKit, or GCD layers (e.g., do NOT use `gobjc`/`libobjc4` or `gnustep-base`).
- Permissive open-source components (MIT / BSD / Apache-2.0, such as `swift-corelibs-libdispatch` or `libblocksruntime`) are allowed.
- System UI libraries (GTK4, Cairo, Pango, GLib, etc.) are allowed for now.

## Documentation

Read the relevant docs before making architectural or toolchain changes:

- [Architecture & Design](docs/ARCHITECTURE.md)
- [Linux / Docker Build Environment](docs/DOCKER.md)
- [Development Workflow & Agent Guide](docs/DEVELOPMENT.md)
- [Debugging aids](docs/DEBUGGING.md) (widget tree dump, `APEKITTEN_DUMP_TREE`)

## Working Conventions

- Keep macOS `#import <Foundation/Foundation.h>` and `#import <AppKit/AppKit.h>` source compatibility in example apps — do not add `#ifdef __linux__` hacks to app code unless strictly unavoidable.
- Objective-C code must compile with ARC (`-fobjc-arc`) under Clang on Linux.
- Keep Foundation and AppKit cleanly separated in their respective directories under `ApeKitten/`.
- Put working plans, backlogs, experiment logs, and bug lists in `docs/plans/*.md` (gitignored).
- Run `./docker/test.sh` (which executes `make clean test` in the `ubuntu:latest` `aarch64` container) for regression testing before committing checkpoints.
