# Native Windows build

Status: the runtime, Foundation and the drawing, text, image and theme parts of the AppKit backend work, tested under
Wine. Windows, views and controls are missing, so the sample apps do not build.

x86_64, clang from [llvm-mingw](https://github.com/mstorsjo/llvm-mingw) (MinGW ABI), cross-compiled on macOS or
Linux without Docker. Libraries come from [MSYS2](https://www.msys2.org) ucrt64 packages.

```sh
scripts/setup-windows-cross.sh          # once: the toolchain and libraries, into windows-cross/
make -f Makefile.windows test           # build and run the tests under wine (WINE=... to choose it)
```

The `.exe` and the DLLs it needs are in `build/windows/bin/`; that folder can be copied to a Windows machine as it is.
Only Wine has been tried.

`make ... test` also writes `build/windows/drawing.png`, a sheet of what the drawing backend renders.

## Wine

A Wine unpacked into `windows-cross/wine-11.23/` (the macOS "Wine Devel" application under `root/`) is used when it is
there, with the prefix `windows-cross/wine-11.23/prefix`; otherwise the installed `wine` and its usual prefix. `WINE`
and `WINEPREFIX` override both. The setup script does not install either. Debugger, Mono and Gecko are switched off
(`WINEDLLOVERRIDES`).

What Wine's GDI+ lacks, and therefore is not tested (the backend asks for it the normal way and Windows provides it):

- trimming with an ellipsis: a text which is too long is cut off
- shaping and ordering of Arabic and Hebrew
- dash offset

## Drawing, text and images

- Shapes and images are GDI+ on top down 32 bit DIB sections, premultiplied ARGB. A `CGContextRef` and a `CGImageRef`
  are types of the backend's own.
- Text is GDI+ (`DrawString` and `MeasureString` with the typographic format). One point is one unit of the user space.
  One line per paragraph, no wrapping. GDI+ takes outline fonts only.
- Clips made from a path are not antialiased (GDI+), so the edges of rounded clips are harder than on Linux.
- Dashes with square caps are drawn with flat ones (GDI+ has no square dash cap).
- The system colours have no dark variant, so the dark colours are fixed; the accent colour is that of the window
  manager. A window has to call `_CRWin32ThemeChanged()` when the system says its settings changed.
- There is no hit testing inside text; a caret position is the width of the prefix
  (`MeasureString`, trailing spaces included).

## C++

Classes of GDI+ are used from C++ files which offer a C interface (`ApeKitten/AppKit/win32/_cr_win32.h`). C++14
without exceptions, RTTI and thread safe statics; no C++ library is linked. A build which collects `*.{c,m}` has to add
these `*.cpp` files and link `gdiplus`, `gdi32`, `dwmapi`, `advapi32`, `ole32` and `user32`.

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
- The classes of blocks come from a DLL: `_NSConcreteGlobalBlock` and `_NSConcreteStackBlock` mean the entry of the
  import table in a file which does not declare them `dllimport`, and the array itself in one which does. The runtime
  accepts both as the class of a block.
