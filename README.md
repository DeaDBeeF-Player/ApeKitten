![ApeKitten logo](docs/images/ApeKittenLogo.jpg)

# ApeKitten

Compile and run macOS Objective-C (ARC + Foundation + AppKit) applications natively on Linux using a minimal custom Objective-C 2.0 runtime, `swift-corelibs-libdispatch`, and a GTK + Cairo-backed Foundation/AppKit layer (`ApeKitten/`). The UI layer builds against **GTK4** (default) or **GTK 3.24 or newer** (`make GTK=3`), as two separate builds of the same sources.

> **Note:** This project was written by the Sonnet 5.5 and Gemini 4 Neon coding agents. There is no guarantee that it will work with any projects other than the ones it has been tested with.

## Quick Start (Ubuntu)

1. **Install dependencies** (`clang`, `libgtk-4-dev` for the GTK4 build, `libgtk-3-dev` for the GTK3 build (3.24 or newer), `libcurl4-openssl-dev`, `libblocksruntime-dev`, `swift-corelibs-libdispatch`, `xvfb`, `make`, `pkg-config`):

   ```sh
   ./scripts/bootstrap-ubuntu.sh
   ```

2. **Build the sample apps:**

   ```sh
   make all
   ```

   `make` builds against GTK4 by default (`GTK=4`) and puts all output in `build/gtk4/`. `make GTK=3 all` builds the
   same programs against GTK3 into `build/gtk3/`; the two backends never share object files, so both can be built in
   one checkout. The GTK3 backend runs all four sample apps and the DeaDBeeF CocoaUI plugin, but it is not complete:
   the parts which are still stubs on GTK3 are marked `CR-GTK3-STUB` in the sources (see
   [GTK backends](docs/ARCHITECTURE.md#gtk-backends)).

   This builds (shown for GTK4; GTK3 builds the same names in `build/gtk3/`):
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
   suites (31 tests). `make test-all` (also `./docker/test.sh`) does a clean build and test run of both backends, one
   after the other. `--suite=NAME,...` on `build/gtk*/apekitten-tests` selects suites, see `docs/DEVELOPMENT.md`.

## Supported Features

A class listed here implements part of Apple's API, not all of it. Methods which do nothing are listed under [Stubs](#stubs).
The AppKit list below is the same on both GTK backends, except for the [GTK3 differences](#gtk3-differences).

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

### AppKit (GTK4 and GTK3)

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

### GTK3 differences

The GTK3 backend (GTK 3.24 or newer) is a second implementation of the same AppKit API. Differences to GTK4:

- The menu bar uses `GtkMenuBar`, context menus are meant to use `GtkMenu` (no popover arrow); `NSPopover` stays a `GtkPopover` (with an arrow). File dialogs use `GtkFileChooserNative`, popup buttons a `GtkComboBoxText`.
- Views clip to their bounds.
- Mouse and keyboard input of custom views goes through one input router on each top-level window, instead of per-view GTK controllers.
- The look follows the GTK3 theme; the style sheet has GTK3 specific rules.
- Not finished yet: the parts which are still stubs on GTK3 are tagged `CR-GTK3-STUB` in the sources, and `tests/gtk3_expected_failures.txt` lists the tests which wait for them (for example context menus, cell editing in tables, drag and drop, popovers and some dialogs).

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
