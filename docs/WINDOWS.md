# Native Windows build

Status: the runtime, Foundation and these parts of the AppKit backend work, tested under Wine: drawing, text, images,
the theme, the application and its event loop, windows, views, input, alerts and controls. `examples/hello-alert`,
`examples/sine-wave` and `examples/image-loader` build and run. Containers (scroll, tab and text views), menus,
toolbars, tables and panels are stubs, so `examples/kitchen-sink` does not work yet.

x86_64, clang from [llvm-mingw](https://github.com/mstorsjo/llvm-mingw) (MinGW ABI), cross-compiled on macOS or
Linux without Docker. Libraries come from [MSYS2](https://www.msys2.org) ucrt64 packages.

```sh
scripts/setup-windows-cross.sh          # once: the toolchain and libraries, into windows-cross/
make -f Makefile.windows test           # build and run the tests under wine (WINE=... to choose it)
make -f Makefile.windows samples        # hello-alert, sine-wave and image-loader, into build/windows/bin
```

To run a sample under Wine: `wine build/windows/bin/sine-wave.exe` (also the targets `sine-wave` and `image-loader`
build one each).

The `.exe` and the DLLs it needs are in `build/windows/bin/`; that folder can be copied to a Windows machine as it is.
Only Wine has been tried.

`make ... test` also writes `build/windows/drawing.png`, a sheet of what the drawing backend renders, and
screenshots into `SHOTS_DIR` (`build/windows`): `window.png`, a window of custom views, and one of each sample's
window or dialog. Under Wine a process cannot read another one's window, so the picture of a sample is taken by a
DLL which the test loads into it (`tests/win32/capture_window.c`). The tests show some windows briefly.
`image-loader` is tested with an HTTP server which the test runs on the local machine;
`CR_TEST_IMAGE_URL=https://...` also loads a picture from the network.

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

## Windows, views and input

- An `NSWindow` is one `HWND`. Views have no windows of their own: the view tree is painted into the window's back
  buffer (a DIB), which `WM_PAINT` copies to the screen. Native controls are child windows.
- Frames are in points; a point is `GetDpiForWindow / 96` pixels. The program is per monitor DPI aware (version 2),
  declared in `app.manifest`, which also asks for version 6 of the common controls. Every program has to link
  `app.rc` (`MANIFEST_OBJ` in the makefile).
- Layout runs from a posted message, and before anything which needs it (painting, hit testing).
- Input goes through the same dispatch as on Linux. A primary click gives the focus to a view which accepts it, and
  Tab moves it.
- An alert is a task dialog (`TaskDialogIndirect`). An alert which is a sheet runs as a modal dialog over its window.
- A sheet is an owned window over a disabled owner.
- Dead keys and input methods are not supported in views yet. `NSScreen` knows the main screen only.
- The stubs are in one file, `ApeKitten/AppKit/win32/CRStubs.m`, in marked sections.

## Controls

- Push buttons, check boxes, radio buttons, entries, popups and sliders are the system's controls (`BUTTON`, `EDIT`,
  `COMBOBOX`, trackbar). They are moved, resized and clipped after layout, and wait in a hidden window while their
  view is in no window, keeping their state.
- Buttons with an image, round or without a border, the segments of a segmented control and the color well are owner
  drawn `BUTTON`s. Labels, separators, the spinner and image views are painted into the back buffer.
- Behind a native control its parent's back buffer is used as the background brush; the control is repainted when
  what is behind it changes. What a view paints over a native control is hidden by the control.
- Native controls draw their own text (with GDI); check box titles do not wrap. They do not follow the dark
  appearance fully. A label's text is GDI+, as all other drawn text.
- The color well opens the system's color dialog, without alpha. An entry has undo but no redo. Owner drawn buttons
  have no hover highlight.

## C++

Classes of GDI+ are used from C++ files which offer a C interface (`ApeKitten/AppKit/win32/_cr_win32.h`). C++14
without exceptions, RTTI and thread safe statics; no C++ library is linked. A build which collects `*.{c,m}` has to add
these `*.cpp` files and link `gdiplus`, `gdi32`, `dwmapi`, `advapi32`, `ole32`, `user32`, `comctl32`, `comdlg32` and
`shcore`.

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
