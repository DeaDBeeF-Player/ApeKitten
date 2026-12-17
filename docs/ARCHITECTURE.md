# Architecture & Design

## Goal

Compile and run an existing macOS Objective-C application (heavily using ARC, Foundation, and AppKit `NSView` / `NSAlert` / etc.) on Linux, with GTK4 + Cairo providing the underlying UI toolkit on Linux.

## Licensing Policy

- **No GPL or LGPL code/dependencies** for the Objective-C runtime, Foundation, AppKit, or GCD layers (no `gobjc`/`libobjc4`, no `gnustep-base`).
- Permissive open-source components (MIT / BSD / Apache-2.0, e.g., `swift-corelibs-libdispatch`, `libblocksruntime`) are allowed.
- System UI libraries (GTK3, Cairo, GLib, etc.) are allowed for now.

## Core Layers

1. **Objective-C Runtime (`runtime/`)**
   - Compiler: `clang` with `-fobjc-arc -fobjc-runtime=gnustep-2.0`.
   - Custom minimal runtime (`runtime/objc/objc.h`, `runtime/objc/runtime.h`, `runtime/objc_runtime.c`, `runtime/objc_msgSend_{aarch64,x86_64}.S`):
     - Class & non-fragile ivar resolution (`__objc_load`)
     - Dynamic dispatch (`objc_msgSend` on `aarch64` and `x86_64`, one assembly file each, picked by the target architecture; on `x86_64` also `objc_msgSend_stret` and `objc_msgSend_fpret`; `objc_msg_lookup_super`)
     - Small-object (tagged pointer) class registration (`objc_registerSmallObjectClass_np`)
     - ARC runtime (`objc_retain`, `objc_release`, `objc_storeStrong`, `objc_autoreleasePoolPush/Pop`, `.cxx_destruct`, zeroing `__weak` references, and retained/copied property accessors) backed by a thread-safe side table.

2. **Foundation (`ApeKitten/Foundation/`)**
   - Permissive, clean-room Foundation layer starting with `NSObject`, `NSString` class cluster (`_NSHeapString`, `NSConstantString`, `_NSTinyString` for `gnustep-2.0` tag-4 small ASCII strings), and `NSLog`.

3. **AppKit (`ApeKitten/AppKit/`)**
   - GTK4 + Cairo-backed AppKit layer:
     - `NSApplication` (`NSApp`, `NSApplicationDelegate`, `-run` -> `GMainLoop`)
     - `NSWindow` (`GtkWindow`) & `NSAlert` (modal `GtkWindow` + nested `GMainLoop`)
     - `NSView` (`GtkDrawingArea` draw func), custom GTK4 `GtkWidget` Auto Layout container (`measure`/`size_allocate`), `NSStackView` (`GtkBox`), `NSControl`/`NSSlider` (`GtkScale`), `NSTextField`, `NSBox`, `NSImage`/`NSImageView`, `NSProgressIndicator`
     - `NSGraphicsContext`, `NSColor`, `NSBezierPath` backed by Cairo with AppKit bottom-left coordinate transform.
   - `ApeKitten/AppKit/gtk/` holds the GTK compatibility layer for the two backends (GTK4 and GTK 3.24, selected with `make GTK=3|4`, which defines `CR_GTK`). `_cr_gtk.h` has the small wrappers for calls which differ between GTK 3 and 4 (containers, geometry, CSS, toplevels, monitors); on GTK4 they forward 1:1. The shared AppKit files include it instead of `<gtk/gtk.h>`.
   - GTK3 is in progress: `make GTK=3 syntax3` counts the compile errors left per file.

## Examples and Tests

- `examples/` — Source-compatible macOS Objective-C apps (`hello-alert`, `sine-wave`, `image-loader`)
- `tests/` — Unit and GTK4/Xvfb regression tests

## Source Compatibility Principle

Application code (e.g., `examples/hello-alert/main.m`) uses standard macOS imports with no `#ifdef __linux__`:

```objc
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
```
