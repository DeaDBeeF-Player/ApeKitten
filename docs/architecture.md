# Architecture & Design

## Goal

Compile and run an existing macOS Objective-C application (heavily using ARC, Foundation, and AppKit `NSView` / `NSAlert` / etc.) on Linux, with GTK3 providing the underlying UI toolkit on Linux.

## Licensing Policy

- **No GPL or LGPL code/dependencies** for the Objective-C runtime, Foundation, AppKit, or GCD layers (no `gobjc`/`libobjc4`, no `gnustep-base`).
- Permissive open-source components (MIT / BSD / Apache-2.0, e.g., `swift-corelibs-libdispatch`, `libblocksruntime`) are allowed.
- System UI libraries (GTK3, Cairo, GLib, etc.) are allowed for now.

## Core Layers

1. **Objective-C Runtime (`runtime/`)**
   - Compiler: `clang` with `-fobjc-arc -fobjc-runtime=gnustep-2.0`.
   - Custom minimal runtime (`runtime/objc/objc.h`, `runtime/objc/runtime.h`, `runtime/objc_runtime.c`, `runtime/objc_msgSend_aarch64.S`):
     - Class & non-fragile ivar resolution (`__objc_load`)
     - Dynamic dispatch (`objc_msgSend` on `aarch64`, `objc_msg_lookup_super`)
     - Small-object (tagged pointer) class registration (`objc_registerSmallObjectClass_np`)
     - ARC runtime (`objc_retain`, `objc_release`, `objc_storeStrong`, `objc_autoreleasePoolPush/Pop`, `.cxx_destruct`, zeroing `__weak` references, and retained/copied property accessors) backed by a thread-safe side table.

2. **Foundation (`Criollo/Foundation/`)**
   - Permissive, clean-room Foundation layer starting with `NSObject`, `NSString` class cluster (`_NSHeapString`, `NSConstantString`, `_NSTinyString` for `gnustep-2.0` tag-4 small ASCII strings), and `NSLog`.

3. **AppKit (`Criollo/AppKit/`)**
   - GTK3 + Cairo-backed AppKit layer:
     - `NSApplication` (`NSApp`, `NSApplicationDelegate`, `-run` -> `gtk_main()`)
     - `NSWindow` (`GtkWindow`) & `NSAlert` (`GtkMessageDialog`)
     - `NSView` (`GtkDrawingArea` + `"draw"` signal), `NSLayoutConstraint`/`NSLayoutDimension` anchors, `NSStackView` (`GtkBox`), `NSControl`/`NSSlider` (`GtkScale` + continuous target/action)
     - `NSGraphicsContext`, `NSColor`, `NSBezierPath` backed by Cairo with AppKit bottom-left coordinate transform.

## Source Compatibility Principle

Application code (e.g., `examples/hello-alert/main.m`) uses standard macOS imports with no `#ifdef __linux__`:

```objc
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
```
