![ApeKitten logo](docs/images/ApeKittenLogo.jpg)

# ApeKitten

Compile and run macOS Objective-C (ARC + Foundation + AppKit) applications natively on Linux using a minimal custom Objective-C 2.0 runtime, `swift-corelibs-libdispatch`, and a GTK4 + Cairo-backed Foundation/AppKit layer (`ApeKitten/`).

> **Note:** This project was written by the Sonnet 5.5 and Gemini 4 Neon coding agents. There is no guarantee that it will work with any projects other than the ones it has been tested with.

## Quick Start (Ubuntu)

1. **Install dependencies** (`clang`, `libgtk-4-dev`, `libgtk-3-dev` (only for the GTK3 work-in-progress, see below), `libcurl4-openssl-dev`, `libblocksruntime-dev`, `swift-corelibs-libdispatch`, `xvfb`, `make`, `pkg-config`):

   ```sh
   ./bootstrap.sh
   ```

2. **Build the sample apps:**

   ```sh
   make all
   ```

   `make` builds against GTK4 by default (`GTK=4`) and puts all output in `build/gtk4/`. `GTK=3` selects the GTK3 build
   directory `build/gtk3/` (the GTK3 backend is not finished yet: `make GTK=3 syntax3` only counts its compile errors per
   file and in total, without writing objects).

   This builds:
   - `build/gtk4/hello-alert` — minimal `NSAlert` (`GtkMessageDialog`) example
   - `build/gtk4/sine-wave` — `NSWindow` + `NSStackView` + two continuous `NSSlider`s + 100px Cairo-drawn sine wave (`NSGraphicsContext` / `NSBezierPath` / `NSColor`)
   - `build/gtk4/image-loader` — pure Auto Layout `NSWindow` with `NSTextField`, `NSBoxSeparator`, `NSProgressIndicator` spinner, `NSImageView` (fit-in-bounds), and `NSURLSession` (`libcurl`) + `dispatch_async`
   - `build/gtk4/kitchen-sink` — the widget showcase

3. **Run the apps** (from a graphical desktop session in Ubuntu):

   ```sh
   ./build/gtk4/hello-alert
   ./build/gtk4/sine-wave
   ./build/gtk4/image-loader
   ```

4. **Run the regression test suite:**

   ```sh
   make test
   ```

   *(Runs under `xvfb-run -a` automatically if `DISPLAY` is unset.)*

   `make GTK=3 test` runs the same suites on GTK3. The widget tests which wait for a later part of the GTK3 work are
   listed in `tests/gtk3_expected_failures.txt` (they count as "expected failures", not as failed; a listed test which
   passes is reported as a failure, so the list stays honest). `make GTK=3 test-core` runs only the backend independent
   suites (31 tests). `--suite=NAME,...` on `build/gtk*/apekitten-tests` selects suites, see `docs/DEVELOPMENT.md`.

## Supported Features

A class listed here implements part of Apple's API, not all of it. Methods which do nothing are listed under [Stubs](#stubs).

### Objective-C runtime and language

- Custom runtime for `clang -fobjc-runtime=gnustep-2.0`: message dispatch, `super` sends, categories, protocols, introspection, tagged small strings
- ARC: retain/release, autorelease pools, zeroing `__weak`, `.cxx_destruct`, atomic and struct properties
- Adding classes and methods at run time, `isa` swizzling
- Blocks, `@autoreleasepool`, `@synchronized`, fast enumeration
- GCD through `swift-corelibs-libdispatch`, with the main queue running in the GLib main loop

### Foundation

- **Objects and values:** `NSObject`, `NSNumber`, `NSValue`, `NSNull`, `NSError`, geometry types
- **Strings:** `NSString`, `NSMutableString`, `NSAttributedString`, `NSMutableAttributedString`, `NSMutableParagraphStyle`, `NSCharacterSet`, `NSScanner`
- **Collections:** `NSArray`, `NSMutableArray`, `NSDictionary`, `NSMutableDictionary`, `NSSet`, `NSMutableSet`, `NSOrderedSet`, `NSIndexSet`, `NSMutableIndexSet`, `NSHashTable`, `NSCache`
- **Data, files and persistence:** `NSData`, `NSFileManager`, `NSBundle` (resources, localized strings), `NSUserDefaults` (saved as JSON), `NSKeyedArchiver`, `NSKeyedUnarchiver`, `NSJSONSerialization`
- **Formatting:** `NSFormatter`, `NSNumberFormatter`
- **Networking:** `NSURL`, `NSURLRequest`, `NSMutableURLRequest`, `NSURLSession`, data tasks, responses (`libcurl`)
- **Events and coordination:** Key-Value Coding, Key-Value Observing, `NSNotificationCenter`, `NSTimer`, `NSRunLoop`, `NSCondition`, `NSUndoManager`

### AppKit (GTK4)

- **Application:** `NSApplication`, the responder chain, target/action, local event monitors, the About panel
- **Windows:** `NSWindow`, `NSPanel`, `NSWindowController`, `NSViewController`, sheets, `NSPopover`, `NSScreen`
- **Views and events:** `NSView` with custom drawing, mouse, scroll and keyboard events, mouse-moved tracking areas
- **Layout:** Auto Layout with a Cassowary solver (`NSLayoutConstraint`, anchors, `NSLayoutGuide`, priorities, hugging and compression resistance, first baselines), autoresizing
- **Containers:** `NSStackView`, `NSGridView`, `NSSplitView`, `NSSplitViewController`, `NSScrollView`, `NSClipView`, `NSTabView`, `NSBox`
- **Controls:** `NSButton` (push, checkbox, radio), `NSTextField`, `NSSecureTextField`, `NSSearchField`, `NSTextView`, `NSComboBox`, `NSPopUpButton`, `NSSegmentedControl`, `NSSlider`, `NSProgressIndicator`, `NSImageView`, `NSColorWell`
- **Tables:** `NSTableView` and `NSOutlineView` (cell and view based), columns, header, selection, cell editing, context menus
- **Menus and toolbars:** `NSMenu`, `NSMenuItem` (menu bar, context menus, key equivalents), `NSToolbar`, `NSToolbarItem`
- **Dialogs:** `NSAlert` (with suppression button), `NSOpenPanel`, `NSSavePanel`, `NSColorPanel`
- **Pasteboard and drag and drop:** `NSPasteboard`, `NSPasteboardItem`, `NSDraggingSession`, `NSDraggingItem`
- **Drawing:** `NSGraphicsContext`, `NSBezierPath`, `NSColor`, `NSColorSpace`, `NSGradient`, `NSAffineTransform`, `NSImage` (including system symbol names), `NSBitmapImageRep`, `NSFont`, `NSFontManager`, string drawing with Pango
- **Other:** `NSWorkspace`, `NSAppearance` (names and comparison)

### Graphics

- **CoreGraphics (Cairo):** graphics state, translate and scale, clipping to a rectangle or mask, fill and stroke colours, rectangles and line paths, image drawing
- **QuartzCore:** `CALayer`, `CATextLayer`, layer drawing delegates
- **simd:** vector and matrix types

### Debugging aids

- Widget tree dump and layout logging through `APEKITTEN_*` environment variables, see [docs/DEBUGGING.md](docs/DEBUGGING.md)

## Stubs

These compile and link, but do nothing or return a fixed value.

- **Metal:** `MTLCreateSystemDefaultDevice()` returns `nil`, so the descriptor classes can be set up but nothing is rendered; `CAMetalLayer -nextDrawable` returns `nil`
- **MediaPlayer:** `MPRemoteCommandCenter`, `MPRemoteCommand`, `MPNowPlayingInfoCenter`, `MPMediaItemArtwork` (no system media controls)
- **CoreImage:** `CIImage`, `CIFilter` (no output image)
- **UniformTypeIdentifiers:** the `UTType*` constants are `nil`; `UTType` only stores an identifier
- **Animation:** `-animator` returns the object itself, `NSAnimationContext` applies changes at once, `CATransaction +begin`, `+commit`, `+flush` do nothing
- **Appearance and text:** `NSVisualEffectView` is a plain view, `NSLayoutManager` is empty, `NSCursor -set` does nothing
- **Application and windows:** `NSApplication -windows`, `-currentEvent`, `-stopModal`, `-stopModalWithCode:`; `NSWindow -recalculateKeyViewLoop`, `-sendEvent:`
- **Views and controls:** `NSView -scrollPoint:`, `-autoscroll:`; `NSClipView -scrollToPoint:`; `NSControl -sizeToFit`
- **Tables:** `NSTableView -beginUpdates`, `-endUpdates`, `-clickedColumn`
- **Foundation:** `NSBundle -objectForInfoDictionaryKey:`, `NSHTTPURLResponse -allHeaderFields`, `NSUndoManager -isRedoing`, `NSPasteboard -pasteboardItems`
