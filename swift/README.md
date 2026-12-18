# Swift interop

Swift programs on Linux which use ApeKitten's Foundation (AppKit comes later), with the stock Swift toolchain: no
patches, and no Objective-C interop in the toolchain's runtime. Experimental.

```
docker/swift-test.sh        # builds and runs swift/examples/* in the image with the toolchain (docker/Dockerfile.swift)
```

## How it works

The Swift compiler has the Objective-C interop in its front end, even on Linux. `-Xfrontend -enable-objc-interop`
turns it on: ClangImporter imports Objective-C headers, and `@objc` and `#selector` are accepted. What is missing is
the platform: the `Foundation` and `ObjectiveC` modules, and an Objective-C runtime which the Swift runtime knows.

- `swift/modules/module.modulemap`: the clang module `Foundation`, which is `ApeKitten/Foundation/Foundation.h`.
- `swift/overlay/Foundation/`: the Swift module `Foundation` on top of that clang module (as on macOS, where the
  overlay and the clang module have the same name). It re-exports `FoundationEssentials` of the toolchain, so
  `Data`, `Date`, `URL`, `UUID`, `Calendar`, `Codable` and the rest are the swift-foundation value types. They do not
  depend on Objective-C. The Objective-C classes (`NSString`, `NSObject`, ...) come from ApeKitten.
  swift-corelibs-foundation (the toolchain's own `Foundation` with its own `NSObject` and `NSString`) is not used.
- `swift/overlay/ObjectiveC/`: the Swift module `ObjectiveC` (clang module: the runtime headers). It defines
  `Selector`, which the compiler needs for `#selector` and maps `SEL` to.
- `runtime/swift_interop.c`: what Swift's code generator expects from the runtimes (see the file):
  - `objc_opt_self`, `objc_alloc`, `objc_allocWithZone`;
  - `swift_getObjCClassMetadata` and `swift_getObjCClassFromMetadata` (the Swift metadata of an Objective-C class is
    a wrapper object);
  - a constructor which replaces the selector names in the section `objc_selrefs` (Apple's representation, which
    the Apple runtime fixes up at load) with this runtime's `SEL`s.
- `libobjc.a` (the runtime alone), because Swift code asks the linker for `-lobjc`; `libapekitten.a` is linked with
  `--whole-archive` because the classes register themselves from constructors.
- Swift refers to a class as `OBJC_CLASS_$_Name`, this runtime defines `._OBJC_CLASS_Name`: the Makefile gives every
  class an alias (`--defsym`) when it links. The linker has to be lld; with `ld.gold` the alias is not relocated in a
  position independent executable.

## Conventions

- The importer renames the way it does for Swift 3 and later: `NSString(utf8String:)`, `.uppercase`, `.length`.
- The implicit conversion of a `String` to a `const char *` argument does not compile (the standard library of
  the Linux toolchain has no support for it with interop on): use `withCString`.

## Not done yet

- Subclasses of Objective-C classes written in Swift do not link: the compiler emits Apple's class layout
  (`OBJC_METACLASS_$_NSObject`, `_objc_empty_cache`, `objc_msgSendSuper2`), not this runtime's `gnustep-2.0` layout.
  Either the runtime learns that layout, or classes are made at run time (`objc_allocateClassPair`, `class_addMethod`)
  with Swift closures as the implementations.
- Bridging `String`, `Array`, `Dictionary`, `Data`, `Date` and `URL` to and from the Objective-C classes.
  ApeKitten's Foundation has no `NSDate`.
- AppKit.
