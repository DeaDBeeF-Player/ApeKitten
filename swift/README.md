# Swift interop

Swift programs on Linux which use ApeKitten's Foundation and AppKit, with the stock Swift toolchain: no patches, and no
Objective-C interop in the toolchain's runtime. Experimental.

```
docker/swift-test.sh        # RUNTIME=gnustep: swift/examples/* which need no subclassing (hello-date, hello-selector)
docker/swift-test-apple.sh  # RUNTIME=apple: all of them, with Swift subclasses of Objective-C classes and AppKit
```

Both build in the image with the toolchain (docker/Dockerfile.swift, `docker/swift-dev.sh`) into `build/swift-gtk3` and
`build/swift-apple-gtk3`. `make GTK=3 RUNTIME=apple swift-test` is what the second script runs.

| | `RUNTIME=gnustep` | `RUNTIME=apple` |
|---|---|---|
| import Foundation, ObjectiveC | yes | yes |
| import AppKit | no | yes |
| create objects, send messages, `#selector` | yes | yes |
| Swift subclass of an Objective-C class | does not link | yes |
| Swift delegates, targets, data sources called by AppKit | no | yes |

## How it works

The Swift compiler has the Objective-C interop in its front end, even on Linux. `-Xfrontend -enable-objc-interop`
turns it on: ClangImporter imports Objective-C headers, and `@objc` and `#selector` are accepted. What is missing is
the platform: the `Foundation`, `ObjectiveC` and `AppKit` modules, and an Objective-C runtime which the Swift runtime
knows.

- `swift/modules/module.modulemap`: the clang modules `Foundation` (`ApeKitten/Foundation/Foundation.h`), `AppKit`
  (`ApeKitten/AppKit/AppKit.h`) and `ObjectiveC` (the runtime headers).
- `swift/overlay/Foundation/`: the Swift module `Foundation` on top of its clang module (as on macOS, where the overlay
  and the clang module have the same name). It re-exports `FoundationEssentials` of the toolchain, so `Data`, `Date`,
  `URL`, `UUID`, `Calendar`, `Codable` and the rest are the swift-foundation value types. They do not depend on
  Objective-C. The Objective-C classes (`NSString`, `NSObject`, ...) come from ApeKitten. swift-corelibs-foundation (the
  toolchain's own `Foundation` with its own `NSObject` and `NSString`) is not used. `swift/overlay/AppKit/` re-exports it.
- `swift/overlay/ObjectiveC/`: the Swift module `ObjectiveC`. It defines `Selector` (which the compiler needs for
  `#selector`, and maps `SEL` to), `ObjCBool` with `_convertBoolToObjCBool`/`_convertObjCBoolToBool` (the compiler
  needs them for every `@objc` method with a `Bool`), `_bridgeAnyObjectToAny` and `autoreleasepool(invoking:)`.
- `runtime/swift_interop.c` (gnustep runtime) and `runtime-apple/swift_interop.c` (see below): what Swift's code
  generator expects from the runtimes: `objc_opt_self`, `objc_alloc`, `objc_allocWithZone`,
  `swift_getObjCClassMetadata` and `swift_getObjCClassFromMetadata` (the Swift metadata of an Objective-C class is a
  wrapper object), `swift_unknownObjectRetain/Release`; the gnustep one also replaces the selector names in the
  section `objc_selrefs` by `SEL`s (the Apple runtime does that for every image).
- `libobjc.a` (the runtime alone), because Swift code asks the linker for `-lobjc`. The Swift programs are linked with
  the objects of ApeKitten (not with `libapekitten.a`: the driver moves an archive in front of the linker options, so
  `--whole-archive` would not apply to it, and its `-lobjc` would then pull the runtime a second time).
- gnustep runtime only: Swift refers to a class as `OBJC_CLASS_$_Name`, that runtime defines `._OBJC_CLASS_Name`: the
  Makefile gives every class an alias (`--defsym`) when it links. The linker has to be lld; with `ld.gold` the alias
  is not relocated in a position independent executable. The Apple runtime has the compiler's names.

## Conventions

- The importer renames the way it does for Swift 3 and later: `NSString(utf8String:)`, `.uppercased`, `.length`. A
  factory method with `instancetype` becomes an initializer. The headers have no nullability, so the API notes
  (generated from the SDK, see "API notes" below) say which results and parameters are not optional: `NSArray(object: x)`,
  `NSButton(title:target:action:)`, `Greeter()`; what the notes do not cover is still an optional (`!`): ApeKitten's own
  methods, and everything whose selector differs from Apple's.
- The implicit conversion of a `String` to a `const char *` argument does not compile (the standard library of the
  Linux toolchain has no support for it with interop on): use `withCString`.
- An Objective-C method which returns `id` cannot be called from Swift: it is imported as `Any?`, and the compiler
  crashes while converting the result, because the standard library of the Linux toolchain has no `_bridgeAnyObjectToAny`
  (a function in the module `Swift`, which no overlay can add). Methods which return a class (`NSString *`) are fine.
  A parameter `id` works (the standard library function `_bridgeAnythingToObjectiveC` is replaced, see below).
- An override of a method with an `id` parameter (`isEqual:`) must use `@objc(isEqual:) func f(_ o: AnyObject?)`
  without `override`: with `Any?` the compiler cannot set up the Bool/Any bridge of the thunk.
- A method which returns a string pointer (`utf8String`) points into the object: keep the `NSString` in a variable.
  Swift releases a temporary at once (Objective-C code relies on the autorelease pool, which a Swift program without
  run loop never drains: wrap such code in `autoreleasepool { }`).

## Swift subclasses of Objective-C classes (RUNTIME=apple)

`swift/examples/hello-subclass`: a `final class Greeter: NSObject` with `@objc` methods, overrides (`description`,
`hash`, `copy`, `isEqual:`) which Objective-C code of ApeKitten calls, `super.description()`, stored properties (a value
and an object), `deinit`, objects released by Swift and by Objective-C; protocol conformance, casts, `[Talker]` and a
plain Swift class. `swift/examples/hello-appkit`: a controller which is the target of a `NSButton`, the
`NSApplicationDelegate` of `-[NSApplication run]` and the data source of a `NSTableView`. Output of
`docker/swift-test-apple.sh` (checked against `expected.txt` of each example):

```
greeting: 42 true
greeting through the runtime: 42
counter: 7
class: _TtC4main7Greeter superclass: NSObject
token set: true
description: true
isEqual: from Objective-C: true hash: 7777
copy from Objective-C: 1 1
deinit count after the Swift scope: 101
in the array: 2
deinit count after the array: 103
array: 2 conforms to Speaker: 9 is Talker: true
type: Talker cast to Greeter: true
native Swift class: 5
held by an NSArray: 1
deinit count at the end: 10103
---
table has 3 rows, asked 1 times for the count and 3 times for a value, clicked 1 by Click, clicked 2 by Click, did finish launching
clicks: 2
```

Why it works with the Apple runtime and not with the gnustep one: swiftc emits Apple's class layout
(`OBJC_CLASS_$_X`, `OBJC_METACLASS_$_NSObject`, `_objc_empty_cache`, `objc_msgSendSuper2`, the sections
`objc_classlist`, `objc_selrefs`, ...), which `runtime-apple/` loads like the classes of clang. What was needed beyond
that, as the answers to the questions which came up (details in `runtime-apple/README.md`):

- (a) **Allocation.** Swift calls `objc_allocWithZone(cls)` (the metadata accessor of the class calls `objc_opt_self`
  once), which sends `+allocWithZone:` if the class has it, else `+alloc`, which ends in `class_createInstance` with
  `ro->instanceSize`. swiftc puts the size of the stored properties into the `class_ro_t` and lists them in the ivar
  list with the field offset variables (`$s...Wvd`), so the runtime's ivar sliding (hidden ivars of the superclass)
  moves the Swift fields as well; subclassing `NSMutableArray` with two properties works.
- (b) **Counting.** For a static type with an Objective-C ancestor the compiler emits `objc_retain`/`objc_release`
  (side table of the runtime) and for `AnyObject` `swift_unknownObjectRetain/Release` (not exported by libswiftCore:
  defined as `objc_retain/release`), and `deinit` is the body of the `-dealloc` which swiftc adds to the class, calling
  `objc_msgSendSuper2(dealloc)` (-> `object_dispose`). But generic code and every `Any` use the value witness table of
  the metadata, which is `$sBOWV` (unknown object), and libswiftCore's one calls `swift_retain`/`swift_release`: they
  count in the second word of the object (where the ivars are), reach 0 at the first release and run the Swift
  deallocation (`deinit` printed too early, then `free` of an object the side table still holds). The program defines
  `$sBOWV` (its symbol comes first) with `objc_retain`/`objc_release` operations, the size, flags and extra inhabitant
  functions copied from libswiftCore. A Swift class without an Objective-C ancestor has `_TtCs12_SwiftObject` as its
  root (`runtime-apple/swift_object.m`, an Objective-C root class with `+self`) and is counted by the Swift runtime;
  `objc_retain`/`objc_release` of such an object (ApeKitten holding it) call `swift_retain`/`swift_release`.
- (c) **The class object.** The class is `OBJC_CLASS_$__TtC4main7Greeter`: the Swift metadata *before* the address
  point (destroy function, value witness table, ivar destroyer) and the fields after the five words of `struct
  objc_class` (flags, sizes, the Description at +64). The runtime keeps bits 0 and 1 of `bits` (they were dropped), and
  the realization is otherwise as for clang classes (`class_ro_t` with the Swift flags is accepted unchanged).
  The `objc_class` fields and the Swift metadata fields overlap differently in libswiftCore, see (d).
- (d) **libswiftCore.so.** `nm -D libswiftCore.so` has no `swift_getInitializedObjCClass`, `swift_updateClassMetadata`,
  `swift_unknownObject*`, `swift_dynamicCastObjC*`, `swift_isaMask`: it is built without interop. For a non-generic
  class the compiler emits the whole metadata statically (the accessor `$s...CMa` is `objc_opt_self` of the class
  symbol), so none of the initialization functions is called and the link needs only what `swift_interop.c` defines.
  But the runtime reads class metadata in the layout *without* interop (flags at +16, Description at +40, no `cache`,
  `vtable`, `bits`), the compiler writes the layout *with* it (Description at +64): a conformance check, a dynamic cast,
  `[Greeter]`, `Any` bridging all crashed in `isCanonicalStaticallySpecializedGenericMetadata` (null Description).
  The Apple runtime therefore fixes every Swift-emitted class when it realizes it (clears the cache field, which it
  does not use, copies the Description to +40) and replaces the superclass field with a stand-in for the Objective-C
  superclass (the Swift runtime walks up the chain, and an Objective-C class has no metadata after its five words); the
  real superclass is kept aside (`_objc_super_of`). `_bridgeAnythingToObjectiveC` is replaced by a function of the
  runtime for class values (the standard library's one casts to protocols; ObjC bridging of `Int`, `String` etc. to
  `NSNumber`/`NSString` is not done: the result is nil).
- (e) **Methods.** The `@objc` methods are listed in the `class_ro_t` with the `...To` thunks (`self`, `_cmd`, arguments:
  the Objective-C calling convention, converting `Bool`, `Any` and so on) and work through `objc_msgSend`, `class_getMethodImplementation`
  and from Objective-C code of ApeKitten (`description`, `hash`, `isEqual:`, `copy`, target and action, delegate
  methods, data source methods). An override calls `super` with `objc_msgSendSuper2`.

## Source compatibility with macOS

`swift/examples/sine-wave/main.swift` is one source file which builds with `swiftc main.swift` on macOS and, unchanged
(no `#if os(Linux)`), against ApeKitten with `RUNTIME=apple`: a Swift `NSView` subclass which draws (`draw(_:)`,
`intrinsicContentSize`), two `NSSlider`s with target/action, an `NSStackView`, Auto Layout constraints, an
`NSApplicationDelegate`. Build and run (in the container; `make GTK=3 RUNTIME=apple swift-run-sine-wave` runs it under
`xvfb-run` when `DISPLAY` is unset; it is built by `swift-test` but not run, it never exits by itself).
Checked with Xvfb screenshots (`scrot`), dragging the sliders with `xdotool` (the Swift actions change the wave).

The headers have no `NS_SWIFT_NAME`, `NS_ENUM` attributes or nullability, so the importer sees different Swift than on
macOS. It is fixed without editing the headers, in this order:

1. **API notes** (`swift/modules/Foundation.apinotes`, `AppKit.apinotes`: clang reads `<Module>.apinotes` next to the
   module map). They are generated: `python3 -I tools/swift-apinotes/gen_apinotes.py` on a Mac reads the headers and
   the notes of the Xcode SDK and ApeKitten's headers, matches the declarations by name and selector, and writes
   `swift/modules/generated/<Module>.apinotes` (nullability of results, parameters and properties, Swift names such as
   `constraint(equalTo:)`, `activate(ignoringOtherApps:)`, `NSView.noIntrinsicMetric`, renamed classes (`Timer`),
   `EnumKind` of the enums (`.regular`, `.buffered`, `.vertical`; the `NS_ENUM` macro of ApeKitten has no
   `enum_extensibility` attribute), `nonswift` availability, designated initializers). The hand-written exceptions are
   in `swift/modules/<Module>.overrides.yaml` (`NSWindowStyleMask`, a `typedef NSUInteger` which is a struct wrapper
   named `NSWindow.StyleMask`; `NSApp` non-optional; the macOS-only names which are kept apart from the imported ones
   with `SwiftPrivate`: `__shared()`, `NSWindow.__title`), merged over the generated file into
   `swift/modules/<Module>.apinotes` (`python3 -I tools/swift-apinotes/gen_apinotes.py --merge`, needs no SDK; `make
   swift-apinotes-check` is a prerequisite of `swift-test`). To add an exception, edit the overrides and merge; to see
   what the generator matched and what not, read `build/swift-apinotes-report.txt`. Details, the behaviour of clang for
   notes which do not match, and what is not covered: `tools/swift-apinotes/README.md`. Whether the interface is the
   same as on macOS: `python3 -I tools/swift-apinotes/diff_interface.py` (symbol graphs of both sides).
2. **Overlay** (`swift/overlay`) for what notes cannot express: `Notification` (a typealias of `NSNotification`),
   `NSRect(x:y:width:height:)`, `.zero` of `NSRect`/`NSPoint`/`NSSize`, `import Foundation` re-exports ObjectiveC
   (`#selector`), `NSApplication.shared` (a class property), `activate(ignoringOtherApps:)`, `NSWindowStyleMask` as an
   `OptionSet` with `.titled`, `.closable`, `.miniaturizable`, `.resizable`, and `NSWindow.title` as a `String`. (`activate(ignoringOtherApps:)` is the name of the generated notes.)
3. Header edits: none.

The `swiftc` module cache does not notice a changed `.apinotes` file: the Makefile empties
`build/.../swift/modcache` when one changes (when calling `swiftc` by hand use `-module-cache-path` with a fresh one).

Still different from macOS: there is no bridging of `String`/`NSString` (only `NSWindow.title` was done by hand; every
other `NSString` property, such as `NSTextField.stringValue`, is an `NSString`), the enums which ApeKitten declares as
a `typedef NSUInteger` with loose constants instead of `NS_ENUM`/`NS_OPTIONS` (7, listed in the report of the
generator; `NSWindowStyleMask` is handled by hand) are not enums, the parameters which ApeKitten declares as `NSInteger`
or `id` where Apple has an enum or a class are not (`addSubview(_:positioned:relativeTo:)`), the members ApeKitten does
not declare or declares with another selector are missing or optional, and `id` returns are still unusable (see
`docs/plans/swift-id-returns.md`; the sample uses none). The window is 24 points higher than on macOS (480x224 for a
480x200 content request).

## Not done, does not work

- A generic Swift class which derives from an Objective-C class (`class Box<T>: NSObject`) aborts at the first use:
  libswiftCore instantiates the metadata at run time and cannot find the Objective-C superclass by its mangled name
  (`failed to demangle superclass of Box from mangled name 'So8NSObjectC'`); it also needs `swift_isaMask` (defined).
- Methods which return `id`, see Conventions. `Any` holding a Swift value (`Int`, `String`, a struct) passed to an
  `id` parameter becomes nil.
- Bridging `String`, `Array`, `Dictionary`, `Data`, `Date` and `URL` to and from the Objective-C classes. ApeKitten's
  Foundation has no `NSDate`.
- A Swift object which derives from no class is not messaged by Objective-C code except `-self`, `-class`, `-isEqual:`,
  `-hash` (`swift_object.m`): no `-description`, no KVC, no `-copy`.
- `swift_getObjCClassMetadata` of the gnustep runtime has no value witness table (an `Any` holding an `NSString`
  crashes there); the gnustep runtime does not support Swift subclasses at all.
- The module `AppKit` was tried with the classes of the example only (button, application, table view). Types that are
  macros or `NS_ENUM` in the headers were not reviewed for the importer.
- Only built and run on aarch64 (Ubuntu with the Swift 6.4.4 toolchain in docker/Dockerfile.swift). The offsets of the
  Swift metadata (+16, +40, +64) are those of this toolchain version.
