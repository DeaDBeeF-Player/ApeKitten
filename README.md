# AppKitLinux (Criollo)

Compile and run macOS Objective-C (ARC + Foundation + AppKit) applications natively on Linux (`aarch64`) using a minimal custom Objective-C 2.0 runtime, `swift-corelibs-libdispatch`, and a GTK4 + Cairo-backed Foundation/AppKit layer (`Criollo/`).

## Quick Start (Ubuntu aarch64 VM in UTM)

1. **Install dependencies** (`clang`, `libgtk-4-dev`, `libcurl4-openssl-dev`, `libblocksruntime-dev`, `swift-corelibs-libdispatch`, `xvfb`, `make`, `pkg-config`):

   ```sh
   ./bootstrap.sh
   ```

2. **Build the sample apps:**

   ```sh
   make all
   ```

   This builds:
   - `build/hello-alert` — minimal `NSAlert` (`GtkMessageDialog`) example
   - `build/sine-wave` — `NSWindow` + `NSStackView` + two continuous `NSSlider`s + 100px Cairo-drawn sine wave (`NSGraphicsContext` / `NSBezierPath` / `NSColor`)
   - `build/image-loader` — pure Auto Layout `NSWindow` with `NSTextField`, `NSBoxSeparator`, `NSProgressIndicator` spinner, `NSImageView` (fit-in-bounds), and `NSURLSession` (`libcurl`) + `dispatch_async`

3. **Run the apps** (from a graphical desktop session in Ubuntu):

   ```sh
   ./build/hello-alert
   ./build/sine-wave
   ./build/image-loader
   ```

4. **Run the regression test suite:**

   ```sh
   make test
   ```

   *(Runs under `xvfb-run -a` automatically if `DISPLAY` is unset.)*

## Layout

- `runtime/` — Minimal Objective-C 2.0 runtime (`gnustep-2.0` ABI, `aarch64` `objc_msgSend`, ARC refcounting, `@autoreleasepool`, zeroing `__weak`)
- `Criollo/Foundation/` — Foundation headers & implementation (`NSObject`, `NSString` class cluster, `NSGeometry`, `NSNotification`)
- `Criollo/AppKit/` — GTK3 + Cairo AppKit layer (`NSApplication`, `NSAlert`, `NSWindow`, `NSView`, `NSStackView`, `NSSlider`, `NSGraphicsContext`, `NSColor`, `NSBezierPath`)
- `examples/` — Source-compatible macOS Objective-C apps (`hello-alert`, `sine-wave`)
- `tests/` — Unit & GTK3/Xvfb regression tests
