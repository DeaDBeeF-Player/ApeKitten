# Swift on ApeKitten

Swift programs written for macOS (`import AppKit`) can be built and run on Linux against ApeKitten with the **stock**
Swift toolchain (tested with 6.4.4), without a patched compiler. This page is the overview; the details are in
[swift/README.md](../swift/README.md) (importing, conventions, limits), [runtime-apple/README.md](../runtime-apple/README.md)
(the second runtime) and [tools/swift-apinotes/README.md](../tools/swift-apinotes/README.md) (the API notes generator).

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
- **API notes** (`swift/modules/*.apinotes`) give the importer what Apple's annotated headers give it on macOS: Swift
  names, non-optional initializers, enums and option sets. They are generated, see below.

## Source compatibility with macOS

The goal is that one source file builds with `swiftc` on macOS and on Linux against ApeKitten. The sample
`swift/examples/sine-wave/main.swift` does: it is checked on both. Rules for samples:

- Do not call Objective-C methods that return `id`; the Linux standard library cannot bridge them
  (planned: API notes `ResultType`).
- Strings: only `NSWindow.title` is bridged to `String` so far; other `NSString` properties take `NSString`.
- No `#if os(Linux)` in a sample unless there is no other way.

## API notes

ApeKitten's headers have none of the Swift annotations (`NS_SWIFT_NAME`, `NS_ENUM`, nullability) that Apple's headers
have. `tools/swift-apinotes/gen_apinotes.py` (macOS, needs Xcode) reads Apple's SDK headers and Apple's own `.apinotes`
and, for every declaration that ApeKitten also has (matched by class and selector), writes the metadata into:

| File | Role |
|---|---|
| `swift/modules/generated/<Module>.apinotes` | generator output only |
| `swift/modules/<Module>.overrides.yaml` | hand-written exceptions, win on conflict |
| `swift/modules/<Module>.apinotes` | merged file that clang reads |

Only facts (names, selectors, nullability, enum kinds) are written, no Apple header text. The generated and merged files
are committed, because the Linux build cannot run the generator (it needs the SDK). After changing the headers or the
overrides run `python3 -I tools/swift-apinotes/gen_apinotes.py` on a Mac (or `--merge` anywhere, without the SDK);
`make swift-apinotes-check` (part of `make swift-test`) fails when the merged files are stale.

Pitfalls: swiftc does not notice changed `.apinotes` files (the Makefile keeps its own module cache and clears it); an
unknown key in a notes file is a hard error; a note for a declaration that does not exist is ignored silently.

`tools/swift-apinotes/diff_interface.py` compares the Swift interface of the modules with the one on macOS (symbol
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
