![ApeKitten logo](docs/images/ApeKittenLogo.jpg)

# ApeKitten

Compile and run macOS Objective-C (ARC + Foundation + AppKit) applications natively on Linux and Windows using a minimal custom Objective-C 2.0 runtime, `swift-corelibs-libdispatch`, and a Foundation/AppKit layer (`ApeKitten/`) with three backends built from the same sources:

- **GTK3** (3.24 or newer, default, `make`) and **GTK4** (4.12 or newer, `make GTK=4`) on Linux, drawing with Cairo and Pango. GTK3 is the primary Linux backend; GTK4 stays supported and tested.
- **Win32** (no GTK) on Windows, drawing with GDI+ and using the system controls, cross-compiled with llvm-mingw; the runtime, Foundation and AppKit are one DLL, `libapekitten.dll`. It runs the sample apps and a large real-world application (the DeaDBeeF music player's `cocoaui` plugin), is tested under Wine, and has been tried by hand on Windows 11 (including 200% display scaling). [docs/WINDOWS.md](docs/WINDOWS.md) says how to build it and what works.

> **Note:** This project was written by the Sonnet 5.5 and Gemini 4 Neon coding agents. There is no guarantee that it will work with any projects other than the ones it has been tested with.

The goal is the behaviour of AppKit itself: where the two differ, the behaviour was measured on a Mac and ApeKitten follows it. ApeKitten does not translate what an application sees: key presses arrive with the physical modifiers (Control is `NSEventModifierFlagControl`, the Windows or Super key is `NSEventModifierFlagCommand`), and key equivalents of menu items are matched literally, so an application chooses its own shortcuts per platform. Classes which only exist to match AppKit's signatures are marked and listed in [docs/STUBS.md](docs/STUBS.md).

## Quick Start (Windows)

Cross-compiled on macOS or Linux, tested under Wine:

```sh
scripts/setup-windows-cross.sh          # once: the toolchain, libraries and (macOS) Wine, into windows-cross/
make -f Makefile.windows samples        # the examples, into build/windows/bin
make -f Makefile.windows test           # build and run the tests under Wine
```

No C++ runtime is needed: the few C++ files use no standard library. See [docs/WINDOWS.md](docs/WINDOWS.md).

## Quick Start (Ubuntu)

1. **Install dependencies.** To build: `clang`, `make`, `pkg-config`, `libgtk-3-dev` (GTK 3.24 or newer, for the default GTK3 build), `libgtk-4-dev` (GTK 4.12 or newer, only for the GTK4 build), `zlib1g-dev` (Flate streams of PDF images), `libcurl4-openssl-dev`, `libblocksruntime-dev` and `swift-corelibs-libdispatch` (built from source into `/usr/local` by the script). To run the tests: `xvfb` and `gsettings-desktop-schemas` (the desktop's dark preference and accent colour, which GTK 3 programs follow only where these schemas are installed), plus `openbox`, `wmctrl`, `xdotool` and `x11-utils` for the tests under a window manager (`make test-wm`, `make test-hidpi`). `poppler-utils` (`pdftocairo`) is not needed to build or to run the tests: one PDF test compares with its output when it is installed and is skipped otherwise.

   ```sh
   ./scripts/bootstrap-ubuntu.sh
   ```

2. **Build the sample apps:**

   ```sh
   make all
   ```

   `make` builds against GTK3 by default (`GTK=3`) and puts all output in `build/gtk3/`. `make GTK=4 all` builds the
   same programs against GTK4 into `build/gtk4/`; the two backends never share object files, so both can be built in
   one checkout. Both backends run all the sample apps and larger real-world applications (see
   [GTK backends](docs/ARCHITECTURE.md#gtk-backends) for how they differ).

   This builds (shown for GTK3; GTK4 builds the same names in `build/gtk4/`):
   - `build/gtk3/hello-alert` — minimal `NSAlert` (`GtkMessageDialog`) example
   - `build/gtk3/sine-wave` — `NSWindow` + `NSStackView` + two continuous `NSSlider`s + 100px Cairo-drawn sine wave (`NSGraphicsContext` / `NSBezierPath` / `NSColor`)
   - `build/gtk3/image-loader` — pure Auto Layout `NSWindow` with `NSTextField`, `NSBoxSeparator`, `NSProgressIndicator` spinner, `NSImageView` (fit-in-bounds), and `NSURLSession` (`libcurl`) + `dispatch_async`
   - `build/gtk3/kitchen-sink` — the widget showcase
   - `build/gtk3/modern-menu` — menus of every kind (menu bar, context menus, popup button). With GTK 3 and on Windows ApeKitten draws the menus of all programs itself (`ApeKitten/AppKit/CRModernMenu.h`); `--system-menus`, or `APEKITTEN_SYSTEM_MENU=1` for any program, starts it with those of the system

3. **Run the apps** (from a graphical desktop session in Ubuntu):

   ```sh
   ./build/gtk3/hello-alert
   ./build/gtk3/sine-wave
   ./build/gtk3/image-loader
   ```

4. **Run the regression test suite:**

   ```sh
   make test
   ```

   *(If `DISPLAY` is unset the suites run in parallel processes, each under an `xvfb-run` of its own; `TEST_JOBS=1`
   runs them in one.)*

   `make test` runs on GTK3 and `make GTK=4 test` runs the same suites on GTK4; all tests pass on both. A test which
   cannot pass on GTK3 yet would be listed in `tests/gtk3_expected_failures.txt` (counted as "expected failure"; a
   listed test which passes is reported as a failure, so the list stays honest). The list is empty now.
   `make test-core` runs only the backend independent suites. `make test-all` (also `./docker/test.sh`) does
   a clean build and test run of both backends, GTK3 first and then GTK4. `--suite=NAME,...` on
   `build/gtk*/apekitten-tests` selects suites, see `docs/DEVELOPMENT.md`. Every test runs in its own autorelease pool
   and fails when it leaves a window open. The Windows backend has its own test program (`make -f Makefile.windows
   test`, about 700 tests under Wine).

   More checks, none of them part of `make test` or `make test-all`:
   - `make test-wm` (also `make GTK=4 test-wm`) runs the suite under openbox on a private display (focus, transient
     dialogs, window close); `make test-all-wm` runs `test-all` and then both of these.
   - `make test-hidpi` (also `make GTK=4 test-hidpi`) runs the sample apps at `GDK_SCALE=1` and `GDK_SCALE=2` on a
     private display with a window manager and checks that every window is exactly twice as big in device pixels at
     scale 2, that SIGTERM ends the apps with status 0, and then runs the suite `hidpi`; about 15 seconds.
   - `make test-pdf-asan` builds the PDF parser suite with AddressSanitizer and UBSan (no GTK, no display) and runs it
     (it needs the sanitizer runtime of clang, `libclang-rt-dev` on Ubuntu).
   - `make syntax3` and `make syntax3-tests` compile-check the GTK-using files against GTK3 without building.

## Supported Features

A class listed here implements part of Apple's API, not all of it. Methods which do nothing are listed under [Stubs](#stubs).
The AppKit list below is the same on all backends (GTK3, GTK4 and Windows), except for the [GTK3 and GTK4 differences](#gtk3-differences)
and [docs/WINDOWS.md](docs/WINDOWS.md).

### Objective-C runtime and language

- Custom runtime for `clang -fobjc-runtime=gnustep-2.0`: message dispatch, `super` sends, categories, protocols, introspection, tagged small strings
- ARC: retain/release, autorelease pools, zeroing `__weak`, `.cxx_destruct`, atomic and struct properties
- Adding classes and methods at run time, `isa` swizzling
- Blocks, `@autoreleasepool`, `@synchronized`, fast enumeration
- GCD through `swift-corelibs-libdispatch`, with the main queue running in the GLib main loop

### Foundation

- **Objects and values:** `NSObject`, `NSNumber`, `NSValue`, `NSNull`, `NSError`, geometry types
- **Strings:** `NSString` and `NSMutableString` (UTF-8 storage, with AppKit's UTF-16 lengths, indexes and ranges), `NSAttributedString` and `NSMutableAttributedString` (run based: font, colour, paragraph style, with the cross-platform text layout used to draw them), `NSMutableParagraphStyle`, `NSCharacterSet`, `NSScanner`
- **Collections:** `NSArray`, `NSMutableArray`, `NSDictionary`, `NSMutableDictionary`, `NSSet`, `NSMutableSet`, `NSCountedSet`, `NSOrderedSet`, `NSMutableOrderedSet`, `NSIndexSet`, `NSMutableIndexSet`, `NSHashTable`, `NSMapTable`, `NSPointerArray`, `NSEnumerator`, `NSCache`, plus `NSMutableData`, `NSDate`, `NSIndexPath`, `NSCharacterSet` and `NSMutableCharacterSet` (`copy`, `mutableCopy`, `isEqual:`, `hash` and the descriptions as in Foundation), `NSSortDescriptor` (`sortedArrayUsingDescriptors:`)
- **Data, files and persistence:** `NSData`, `NSFileManager`, `NSBundle` (resources, localized strings), `NSUserDefaults` (saved as JSON), `NSKeyedArchiver`, `NSKeyedUnarchiver`, `NSJSONSerialization`
- **Formatting:** `NSFormatter`, `NSNumberFormatter`
- **Networking:** `NSURL`, `NSURLRequest`, `NSMutableURLRequest`, `NSURLSession`, data tasks, responses (`libcurl`)
- **Events and coordination:** Key-Value Coding, Key-Value Observing, `NSNotificationCenter`, `NSTimer`, `NSRunLoop`, `NSCondition`, `NSUndoManager` (groups per run loop pass, action names, one manager per window)

### AppKit (GTK3, GTK4 and Windows)

- **Application:** `NSApplication` (with `applicationIconImage`, used for the window icons on Windows), the responder chain, target/action, local event monitors, the About panel
- **Windows:** `NSWindow`, `NSPanel`, `NSWindowController`, `NSViewController`, sheets, `NSPopover`, `NSScreen`
- **Views and events:** `NSView` with custom drawing, mouse, scroll and keyboard events, mouse-moved tracking areas
- **Layout:** Auto Layout with a Cassowary solver (`NSLayoutConstraint`, anchors, `NSLayoutGuide`, priorities, hugging and compression resistance, first baselines), autoresizing
- **Containers:** `NSStackView`, `NSGridView`, `NSSplitView`, `NSSplitViewController`, `NSScrollView`, `NSClipView`, `NSTabView`, `NSBox`
- **Controls:** `NSButton` (push, checkbox, radio), `NSTextField` (with a real `NSTextFieldCell`, formatters, and AppKit's editing notifications, delegate commands and text movements), `NSSecureTextField`, `NSSearchField`, `NSText` and `NSTextView`, `NSComboBox`, `NSPopUpButton`, `NSSegmentedControl` (rounded in toolbars), `NSSlider`, `NSProgressIndicator`, `NSImageView`, `NSColorWell`
- **Tables:** `NSTableView` and `NSOutlineView` (cell and view based), columns, header, selection (source lists draw a run of selected rows as one block), cell editing (F2 and Return, Tab and Shift-Tab between the cells of a row, Escape, `control:textShouldBeginEditing:` and `textShouldEndEditing:`, `willDisplayCell:`), context menus, drag and drop of rows (pasteboard writers, validate/accept drop, drop feedback, a picture of the row)
- **Menus and toolbars:** `NSMenu`, `NSMenuItem` (menu bar, context menus, key equivalents matched literally against the physical modifiers), `NSToolbar` and `NSToolbarItem` with AppKit's item metrics
- **Popovers:** `NSPopover` (transient or application defined, delegate, positioning edge and flip, input to the views inside)
- **Dialogs:** `NSAlert` (with suppression button), `NSOpenPanel`, `NSSavePanel`, `NSColorPanel`
- **Focus and the keyboard:** first responder, Tab and Shift-Tab, default button, `NSWindow` key and main state and window manager close
- **Pasteboard and drag and drop:** `NSPasteboard`, `NSPasteboardItem`, `NSDraggingSession`, `NSDraggingItem` (drags inside the application and to the application from other programs: files as `public.file-url`, text; drags to other programs offer files and text as copy)
- **Mouse and events:** all mouse buttons, scroll, modifier changes, cursor rects, local event monitors
- **Drawing:** `NSGraphicsContext`, `NSBezierPath`, `NSColor`, `NSColorSpace`, `NSGradient`, `NSAffineTransform`, `NSImage` (including system symbol names and PDF images, see [Graphics](#graphics)), `NSBitmapImageRep`, `NSFont` (with bold, italic and weight traits), `NSFontManager`, string drawing with Pango (GTK) or GDI+ (Windows)
- **HiDPI:** `backingScaleFactor` is the scale of the window and its monitor (`GDK_SCALE`), layout is in points, images drawn by a handler are sharp at the scale of the screen, hairlines are one device pixel
- **Other:** `NSWorkspace`, `NSAppearance` (names and comparison)

### GTK3 differences

GTK3 (3.24 or newer) is the baseline and the default backend. GTK4 (4.12 or newer) is the other backend: the same AppKit API, built from the same sources, still supported and tested (`make GTK=4`). How the two differ:

- GTK3: the menu bar uses `GtkMenuBar`, context menus use `GtkMenu` (no popover arrow); `NSPopover` stays a `GtkPopover` (with an arrow). File dialogs use `GtkFileChooserNative`, popup buttons a `GtkComboBoxText`, the list of an `NSComboBox` is a `GtkMenu`. GTK4: `GtkPopoverMenuBar`/`GtkPopoverMenu`, `GtkFileDialog`; an `NSComboBox` has no list yet, it is a plain field.
- GTK3: views clip to their bounds.
- GTK3: mouse and keyboard input of custom views goes through one input router on each top-level window, instead of the per-view GTK controllers of GTK4.
- The look follows the GTK theme; the style sheet has GTK3 specific rules.
- GTK3: the file dialogs are `GtkFileChooserNative` (the desktop's own dialog through the portal where there is one). The colour panel is the library's own window on both. `tests/gtk3_expected_failures.txt` lists the tests which wait for a missing part on GTK3; it is empty now. GTK4 has no such list.

### Graphics

- **CoreGraphics (Cairo):** graphics state, translate and scale, clipping to a rectangle or mask, fill and stroke colours, rectangles and line paths, image drawing
- **PDF images:** `NSImage` loads a PDF (recognised by its header) as a vector image and draws it at the pixel size of the destination, also as a template image with a tint. `ApeKitten/PDF/` has a parser for the PDF subset of icons (paths, fills, strokes, clips, transforms, Flate streams with zlib) and a replay through the CoreGraphics layer. It is not a general PDF renderer (no text, shadings and patterns are ignored); a damaged file gives an empty image, not a crash (`make test-pdf-asan`)
- **QuartzCore:** `CALayer`, `CATextLayer`, layer drawing delegates
- **simd:** vector and matrix types

### Debugging aids

- Widget tree dump and layout logging through `APEKITTEN_*` environment variables, see [docs/DEBUGGING.md](docs/DEBUGGING.md)

## Stubs

These compile and link, but do nothing or return a fixed value. Classes and methods which only exist to match AppKit's signatures (`NSText` beyond what `NSTextView` backs, the cell classes, parts of `NSCell`) are marked `APEKITTEN STUB` in the code and listed in [docs/STUBS.md](docs/STUBS.md).

- **Metal:** `MTLCreateSystemDefaultDevice()` returns `nil`, so the descriptor classes can be set up but nothing is rendered; `CAMetalLayer -nextDrawable` returns `nil`
- **MediaPlayer:** `MPRemoteCommandCenter`, `MPRemoteCommand`, `MPNowPlayingInfoCenter`, `MPMediaItemArtwork` (no system media controls)
- **CoreImage:** `CIImage`, `CIFilter` (no output image)
- **UniformTypeIdentifiers:** the `UTType*` constants are `nil`; `UTType` only stores an identifier
- **Animation:** `-animator` animates the frame and opacity of a window, the frame of a view, the constant of a constraint and the properties which a class or a program gives an animation; everything else is set at once; `setFrame:display:animate:` returns before the animation ends; layers have no animations; `CATransaction +begin`, `+commit`, `+flush` do nothing
- **Appearance and text:** `NSVisualEffectView` is a plain view, `NSLayoutManager` is empty, `NSCursor -set` does nothing
- **Application and windows:** `NSApplication -windows`, `-currentEvent`, `-stopModal`, `-stopModalWithCode:`; `NSWindow -recalculateKeyViewLoop`, `-sendEvent:`
- **Views and controls:** `NSView -scrollPoint:`, `-autoscroll:`; `NSClipView -scrollToPoint:`; `NSControl -sizeToFit`
- **Tables:** `NSTableView -beginUpdates`, `-endUpdates`, `-clickedColumn`
- **Foundation:** `NSBundle -objectForInfoDictionaryKey:`, `NSHTTPURLResponse -allHeaderFields`, `NSPasteboard -pasteboardItems`; `NSUndoManager -prepareWithInvocationTarget:` is not implemented (no `NSInvocation`) and misuse which AppKit raises as an exception is only logged
