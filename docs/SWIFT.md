# Swift on ApeKitten

Swift programs written for macOS (`import AppKit`) can be built and run on Linux against ApeKitten with the **stock**
Swift toolchain (tested with 6.4.4), without a patched compiler. This page is the overview; the details are in
[swift/README.md](../swift/README.md) (importing, conventions, limits), [runtime-apple/README.md](../runtime-apple/README.md)
(the second runtime) and [tools/swift-headers/README.md](../tools/swift-headers/README.md) (the header annotation tool).

## How it works

- The compiler runs with `-Xfrontend -enable-objc-interop`, so its Clang importer reads ApeKitten's Objective-C headers.
  The clang module map (`swift/modules/module.modulemap`) and the Swift overlay modules `Foundation`, `ObjectiveC` and
  `AppKit` (`swift/overlay/`) provide what Apple's SDK provides on macOS. `Foundation` re-exports swift-foundation
  (`FoundationEssentials`: `Data`, `Date`, `URL`, `UUID`), not swift-corelibs-foundation, which would clash with
  ApeKitten's `NSObject` and `NSString`.
- The entry points that Swift's generated code expects from an Objective-C runtime (`objc_opt_self`, `objc_alloc`,
  class metadata wrappers, `objc_selrefs`) are in `runtime/swift_interop.c` and `runtime-apple/swift_interop.c`.
- **Two runtimes, chosen when building** with `make RUNTIME=gnustep|apple`:
  - `gnustep` (default, `runtime/`): Swift can import and call Objective-C classes. Swift subclasses of Objective-C
    classes do not work, because the compiler emits Apple's class layout.
  - `apple` (`runtime-apple/`): implements Apple's non-fragile ABI. Swift subclasses of Objective-C classes,
    overrides called from Objective-C, `super` calls, stored properties and AppKit calling back into Swift
    (target/action, delegates, data sources) work.
- **Annotated headers**: ApeKitten's headers carry Apple's annotations (nullability, Swift names, enums and option
  sets, designated initializers), which is what the importer needs. See below.

## Source compatibility with macOS

The goal is that one source file builds with `swiftc` on macOS and on Linux against ApeKitten. The sample
`swift/examples/sine-wave/main.swift` does: it is checked on both. Rules for samples:

- Do not call Objective-C methods that return `id`; the Linux standard library cannot bridge them
  (planned: API notes `ResultType`).
- Strings: only `NSWindow.title` is bridged to `String` so far; other `NSString` properties take `NSString`.
- No `#if os(Linux)` in a sample unless there is no other way.

## Annotated headers

ApeKitten's `Foundation/*.h` and `AppKit/*.h` carry the annotations that Apple's headers have: `NS_ASSUME_NONNULL_BEGIN/END`
regions with explicit `nullable`, `NS_SWIFT_NAME`, `NS_ENUM`/`NS_OPTIONS`/`NS_CLOSED_ENUM`, `NS_TYPED_ENUM`,
`NS_REFINED_FOR_SWIFT`, `NS_SWIFT_UNAVAILABLE`, `NS_DESIGNATED_INITIALIZER`, `getter=isFoo`. The macros are in
`ApeKitten/Foundation/NSObjCRuntime.h`, spelled as Apple's. The annotations are **always identical to Apple's**: where the
implementation does not behave as the annotation says (it accepts `nil` where Apple says nonnull), the `.m` file gets a
cast or a narrow pragma, never the header a different annotation.

`tools/swift-headers/annotate_headers.py` (macOS only, needs the Xcode SDK) put them there and keeps them in step: it reads
Apple's SDK headers and `.apinotes`, matches declarations by class and selector, and edits ApeKitten's headers in place
(idempotent; no Apple text or comments are copied). Run it after adding or changing a declaration that exists in Apple's
SDK; `--check` writes nothing and exits 1 if a header would change. It writes `build/swift-headers-report.txt`:
declarations that only ApeKitten has, and places where ApeKitten's signature differs from Apple's. Details:
[tools/swift-headers/README.md](../tools/swift-headers/README.md).

What a header cannot say stays in the hand-written `swift/modules/<Module>.apinotes` (clang reads one file per module,
named like the module, next to `module.modulemap`): `SwiftPrivate` for `NSApplication.sharedApplication` and
`NSWindow.title` (their macOS form is in the overlay) and `NSApp` non-optional. `Foundation.apinotes` is empty.

Pitfalls: swiftc does not notice changed `.apinotes` files (the Makefile keeps its own module cache and clears it); an
unknown key in a notes file is a hard error; a note for a declaration that does not exist is ignored silently.

`tools/swift-headers/diff_interface.py` compares the Swift interface of the modules with the one on macOS (symbol
graphs); its summary is the list of what is still different (mostly `String`/`NSString` bridging, `id` and
`NSInteger` parameters where Apple has classes or enums, members ApeKitten lacks).

## Building and testing

The toolchain lives in a container (`docker/Dockerfile.swift`, `docker/swift-dev.sh`):

```
docker/swift-test.sh          # RUNTIME=gnustep: hello-date, hello-selector
docker/swift-test-apple.sh    # RUNTIME=apple: all examples, including Swift subclasses and AppKit callbacks
./docker/swift-dev.sh exec make GTK=3 RUNTIME=apple swift-run-sine-wave   # opens the sine-wave sample (Xvfb if no DISPLAY)
```

On a Mac, `swiftc swift/examples/sine-wave/main.swift` builds the same sample against real AppKit.

## Known limits

`id` returns, Swift values passed as `id`, generic Swift subclasses of Objective-C classes, Swift subclasses on the
gnustep runtime, `String`/`NSString` bridging beyond `NSWindow.title`, the metadata offsets that are fixed to the
Swift version, and no coverage by `make test-all` (it needs the Swift toolchain). The full list is in
[swift/README.md](../swift/README.md).

A `CGContext` or `CGImage` cannot be used from Swift on Linux. The importer knows `CGContextRef` and `CGImageRef` by their
names and makes them classes with reference counting (an attribute such as `swift_wrapper` does not change that), but
they point to a `cairo_t` and a `cairo_surface_t`: the first `objc_retain` of a context crashes. For that reason the
CoreGraphics functions have no Swift method names. Draw with `NSBezierPath`, `NSColor`, `NSImage` and `NSString`.
