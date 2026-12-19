# Native Windows build

Status: the runtime and Foundation work, tested under Wine. There is no AppKit backend yet, so the sample apps do not
build.

x86_64, clang from [llvm-mingw](https://github.com/mstorsjo/llvm-mingw) (MinGW ABI), cross-compiled on macOS or
Linux without Docker. Libraries come from [MSYS2](https://www.msys2.org) ucrt64 packages.

```sh
scripts/setup-windows-cross.sh          # once: the toolchain and libraries, into windows-cross/
make -f Makefile.windows test           # build and run the tests under wine (WINE=... to choose it)
```

The `.exe` and the DLLs it needs are in `build/windows/bin/`; that folder can be copied to a Windows machine as it is.
Only Wine has been tried.

## What differs from Linux

| Part | Linux | Windows |
|---|---|---|
| Main loop, timers | GLib | Win32 messages and thread timers |
| Main queue of libdispatch | `runtime/dispatch_glib_bridge.c` | `runtime/dispatch_win32_bridge.c` |
| Files, folders, HTTP | `ApeKitten/Foundation/posix/` (libcurl) | `ApeKitten/Foundation/win32/` (WinHTTP) |
| `objc_msgSend` | System V | Win64, in the same `objc_msgSend_x86_64.S` |

## Things to keep in mind

- `long` is 32 bit. The compiler emits class structures with `long` fields, and `NSInteger` is `intptr_t`.
- There are no weak symbols: use a function pointer which the other part sets.
- libdispatch's headers are written for Microsoft's C library; `runtime/win32/include` stands in front of them.
- Objective-C exceptions are off (`-fno-exceptions`).
- A file which belongs to one system is empty on the other (`#ifdef _WIN32`), so a build system may compile all.
