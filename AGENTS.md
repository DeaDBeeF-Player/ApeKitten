# AGENTS.md

## Project Overview

**ApeKitten** is an experiment in compiling and running macOS Objective-C (ARC + Foundation + AppKit) applications natively on Linux and Windows, with an AppKit implementation on GTK (GTK 3.24 or newer by default, or GTK4 as a separate build, `make GTK=3|4`) or on Win32 (`Makefile.windows`), and a Foundation layer of its own.

## Repository Layout

- `runtime/` — Objective-C runtime headers (`objc/`) and minimal runtime/ARC stubs
- `ApeKitten/` — Cocoa-compatible framework umbrella (`-IApeKitten`):
  - `ApeKitten/Foundation/` — Foundation headers and implementation/stubs (`#import <Foundation/Foundation.h>`); what it needs from the operating system is in `_CRPlatform.h`, implemented by `posix/` and `win32/`
  - `ApeKitten/AppKit/` — AppKit headers and implementation/stubs (`#import <AppKit/AppKit.h>`). The shared files include no toolkit header: they reach the toolkit only through the backend interface in `backend/` (`_crb_*.h`, `CRViewPeer.h`, `CRWindowPeer.h`), which each backend implements: `gtk/` for both GTK versions (with `gtk/_cr_gtk.h`, the wrappers of the GTK calls which differ between GTK3 and GTK4), `gtk3/` and `gtk4/` the files of one version, `win32/` the Windows backend (see `docs/ARCHITECTURE.md`)
  - `ApeKitten/PDF/` — parser and CoreGraphics replay of icon PDFs (plain C with zlib, no GTK), used by `NSImage`
- `scripts/` — `bootstrap-ubuntu.sh`, `xvfb-wm.sh` (openbox on display `:98`), `test-hidpi.sh`
- `examples/` — Minimal Objective-C test applications (starting with `examples/hello-alert/main.m`)
- `tests/` — Regression test suite (`make test` / `./docker/test.sh`)
- `docker/` — Dockerfiles and scripts for building and testing on Linux (`ubuntu:latest`, `aarch64`)
- `docs/` — Project documentation (tracked in git)
- `docs/plans/` — Local plans, backlogs, and bug notes (gitignored)

## Licensing

ApeKitten itself is released under the MIT license (see `LICENSE`). The libraries it is built against, such as GTK, Cairo, Pango, GLib, `swift-corelibs-libdispatch` and `libblocksruntime`, have their own licenses, which may differ depending on the build configuration.

## Documentation

Read the relevant docs before making architectural or toolchain changes:

- [Architecture & Design](docs/ARCHITECTURE.md)
- [Linux / Docker Build Environment](docs/DOCKER.md)
- [Development Workflow & Agent Guide](docs/DEVELOPMENT.md)
- [Swift on ApeKitten](docs/SWIFT.md) (stock Swift toolchain, the two runtimes, API notes)
- [Debugging aids](docs/DEBUGGING.md) (widget tree dump, `APEKITTEN_DUMP_TREE`)
- [Native Windows build](docs/WINDOWS.md) (`Makefile.windows`, cross-compiled, tested under Wine)

## Working Conventions

- Keep macOS `#import <Foundation/Foundation.h>` and `#import <AppKit/AppKit.h>` source compatibility in example apps — do not add `#ifdef __linux__` hacks to app code unless strictly unavoidable.
- Objective-C code must compile with ARC (`-fobjc-arc`) under Clang on Linux.
- Keep Foundation and AppKit cleanly separated in their respective directories under `ApeKitten/`.
- Keep the documentation, code comments, commit messages and other text in this repository project-agnostic: do not tie them to any particular application or project that happens to use ApeKitten. ApeKitten is meant to be reusable by many projects over time, so describe what it does and how to use it in general terms, and refer to a specific consumer only when it is unavoidable (for example, a compatibility note that names the application which needs it).
- Put working plans, backlogs, experiment logs, and bug lists in `docs/plans/*.md` (gitignored).
- For behaviour that needs a window manager (focus, decorations, transient dialogs, WM close) use `scripts/xvfb-wm.sh start` (openbox on its own display `:98`) or `make test-wm`; never run a WM on the shared no-WM display `:99` (see `docs/DEVELOPMENT.md`).
- Run `./docker/test.sh` (which executes `make test-all`, a clean build and test run of both GTK backends, in the `ubuntu:latest` `aarch64` container) for regression testing before committing checkpoints. A change in a shared file must keep both backends building: GTK4 tests all passing (`make GTK=4 test`), GTK3 (the default, `make test`) with no new failures beyond `tests/gtk3_expected_failures.txt` (empty now); `make syntax3 syntax3-tests` must print 0. Other checks: `make test-wm` (under a window manager), `make test-hidpi` (scale 2), `make test-pdf-asan` (PDF parser under sanitizers).
