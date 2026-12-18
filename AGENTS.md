# AGENTS.md

## Project Overview

**ApeKitten** is an experiment in compiling and running macOS Objective-C (ARC + Foundation + AppKit) applications natively on Linux, using a GTK-backed AppKit implementation (GTK 3.24 or newer by default, or GTK4 as a separate build, `make GTK=3|4`) and a Linux-compatible Foundation layer.

## Repository Layout

- `runtime/` — Objective-C runtime headers (`objc/`) and minimal runtime/ARC stubs
- `ApeKitten/` — Cocoa-compatible framework umbrella (`-IApeKitten`):
  - `ApeKitten/Foundation/` — Foundation headers and implementation/stubs (`#import <Foundation/Foundation.h>`)
  - `ApeKitten/AppKit/` — AppKit headers and implementation/stubs (`#import <AppKit/AppKit.h>`); `gtk/` is the GTK3/GTK4 compatibility layer, `gtk3/` and `gtk4/` the per-backend files. Shared files call GTK only through `gtk/_cr_gtk.h` wrappers (see `docs/ARCHITECTURE.md`)
  - `ApeKitten/PDF/` — parser and CoreGraphics replay of icon PDFs (plain C with zlib, no GTK), used by `NSImage`
- `scripts/` — `bootstrap-ubuntu.sh`, `xvfb-wm.sh` (openbox on display `:98`), `test-hidpi.sh`
- `examples/` — Minimal Objective-C test applications (starting with `examples/hello-alert/main.m`)
- `tests/` — Regression test suite (`make test` / `./docker/test.sh`)
- `docker/` — Dockerfiles and scripts for building and testing on Linux (`ubuntu:latest`, `aarch64`)
- `docs/` — Project documentation (tracked in git)
- `docs/plans/` — Local plans, backlogs, and bug notes (gitignored)

## Licensing Policy

- **No GPL or LGPL code/dependencies** for the Objective-C runtime, Foundation, AppKit, or GCD layers (e.g., do NOT use `gobjc`/`libobjc4` or `gnustep-base`).
- Permissive open-source components (MIT / BSD / Apache-2.0, such as `swift-corelibs-libdispatch` or `libblocksruntime`) are allowed.
- System UI libraries (GTK3, GTK4, Cairo, Pango, GLib, etc.) are allowed for now.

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
- For behaviour that needs a window manager (focus, decorations, transient dialogs, WM close) use `scripts/xvfb-wm.sh start` (openbox on its own display `:98`) or `make test-wm`; never run a WM on the shared no-WM display `:99` (see `docs/DEVELOPMENT.md`).
- Run `./docker/test.sh` (which executes `make test-all`, a clean build and test run of both GTK backends, in the `ubuntu:latest` `aarch64` container) for regression testing before committing checkpoints. A change in a shared file must keep both backends building: GTK4 tests all passing (`make GTK=4 test`), GTK3 (the default, `make test`) with no new failures beyond `tests/gtk3_expected_failures.txt` (empty now); `make syntax3 syntax3-tests` must print 0. Other checks: `make test-wm` (under a window manager), `make test-hidpi` (scale 2), `make test-pdf-asan` (PDF parser under sanitizers).
