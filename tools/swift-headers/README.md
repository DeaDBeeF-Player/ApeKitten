# swift-headers

Keeps the annotations of ApeKitten's Foundation and AppKit headers (`ApeKitten/Foundation/*.h`,
`ApeKitten/AppKit/*.h`) equal to Apple's, so that the Swift importer sees the same interface as on macOS. Python 3
standard library only (3.9 or newer); run it with `python3 -I`.

**The tool reads the Xcode SDK installed on the machine, so it runs on macOS only** (`xcrun --show-sdk-path`, `clang`).
It writes only facts (nullability, Swift names, enum kinds, designated initializers); no text or comment of Apple's
headers is copied into the repository.

## The rule

A declaration which exists in Apple's SDK carries exactly Apple's annotations in ApeKitten's header: `nullable`,
`NS_ASSUME_NONNULL_BEGIN/END`, `NS_SWIFT_NAME`, `NS_ENUM`/`NS_OPTIONS`/`NS_CLOSED_ENUM`, `NS_TYPED_ENUM`,
`NS_REFINED_FOR_SWIFT`, `NS_SWIFT_UNAVAILABLE`, `NS_DESIGNATED_INITIALIZER`, `getter=`. A header never keeps an annotation
that differs from Apple's because the implementation behaves differently (for example accepts `nil` where Apple says
nonnull): the implementation is made to compile with a cast or a narrow `#pragma clang diagnostic` in the `.m` file.
The macros are in `ApeKitten/Foundation/NSObjCRuntime.h`, spelled as in Apple's headers.

## Files

| file | what |
|---|---|
| `tools/swift-headers/annotate_headers.py` | reads Apple's headers and `.apinotes`, edits ApeKitten's headers in place, idempotent |
| `tools/swift-headers/diff_interface.py` | compares the Swift interface of AppKit/Foundation on macOS and in the Swift container |
| `swift/modules/<Module>.apinotes` | hand-written, small: what a header cannot say (see below) |
| `build/swift-headers-report.txt` | report of the last run (not in git) |

## Run

```
python3 -I tools/swift-headers/annotate_headers.py           # rewrites the headers, prints a summary
python3 -I tools/swift-headers/annotate_headers.py --check   # writes nothing, exits 1 if a header would change
```

After a change of a header (or when adding a declaration that Apple has) run it on a Mac; it must print
`0 headers written` the second time. Review `git diff` and `build/swift-headers-report.txt`.

## How it works

1. `clang -fsyntax-only -Xclang -ast-dump` over `#import <Foundation/Foundation.h>` / `<AppKit/AppKit.h>` of the SDK
   (twice: normally, and with the attribute macros emptied, because a type qualified by a macro such as `NS_SWIFT_NAME`
   is printed without its nullability), and over ApeKitten's `<AppKit/AppKit.h>` with the flags of the Makefile. Source
   locations of the dump give the places where text is inserted; the existing attributes are read from the header text.
2. Apple's `Foundation.apinotes`, `AppKit.apinotes` and `ObjectiveC.apinotes` (shipped in the SDK) are read with a small
   YAML reader: most Swift names, enum kinds, `SwiftWrapper`, `SwiftPrivate` and `Availability: nonswift` come from there.
3. ApeKitten's declarations are matched with Apple's by name (class, protocol, selector and `+`/`-`, property, enum,
   typedef, global, function). A member is looked up in Apple's class with all its categories (whatever header they
   are in: `-[NSObject performSelectorOnMainThread:withObject:waitUntilDone:]` is in `NSThread.h`), its superclasses,
   and their protocols; for a protocol also in the class of the same name (ApeKitten's `@protocol NSObject` has methods
   which Apple declares in categories of the class `NSObject`), and for a class also in the protocols which
   ApeKitten's class adopts. A property for which Apple has only the setter (`NSColorPanel`: `setTarget:`) gets the
   nullability of the setter's parameter.
4. Three passes: structure (the `NS_ASSUME_NONNULL` regions, `NS_ENUM` spelling and underlying type, `typedef enum`
   conversion), declarations (members, globals, functions), and a verifying pass that must change nothing.
5. Text is inserted, ApeKitten's formatting is kept. A pointer to a pointer gets a keyword per level
   (`NSError * _Nullable * _Nullable`), block types the prefix form.

Headers excluded: `_CRAppKitInternal.h`, `CRCassowary.h` (not API).

## Report

`build/swift-headers-report.txt` lists, besides the counts:

- `ApeKitten only`: declarations that Apple's SDK has not (class, protocol, member, global, function, enum, typedef);
- `signature differs from Apple's`: `name | ApeKitten signature | Apple signature` (an `id` or `NSUInteger` where Apple has a
  class or an enum, a missing `readonly`, ...). The tool does not change types, only annotations; each entry is a
  place where ApeKitten's declaration should be made equal to Apple's by hand when the implementation allows;
- `enums to convert by hand`: a `typedef NSUInteger` Apple has as `NS_OPTIONS` that has no constants in ApeKitten.

## What is left in `.apinotes`

`swift/modules/AppKit.apinotes` has three entries that are not Apple's: `SwiftPrivate` for `NSApplication
sharedApplication` and `NSWindow.title` (their macOS form is in `swift/overlay/AppKit`), and `NSApp` non-optional.
`swift/modules/Foundation.apinotes` is empty. clang takes one file per module, named like the module, next to
`module.modulemap`. An unknown key is an error, a note for a declaration that does not exist is ignored silently. The Swift
module cache does not notice a changed `.apinotes`: the Makefile empties it (`modcache.stamp`).

## diff_interface.py

```
python3 -I tools/swift-headers/diff_interface.py --output build/swift-headers-diff-after.txt [--list-missing] [--no-build] [--refresh-mac]
```

Dumps the Swift interface of the modules as symbol graphs: on macOS with `xcrun swift-symbolgraph-extract`, on Linux
with `make swift-symbolgraph` in the Swift container (`docker/swift-dev.sh`; the Makefile compiles the overlay once more
with `-emit-symbol-graph`). The members are matched by USR, else by the Swift path, and compared as text without
attributes: per type the members which differ are printed with the category `name`, `kind`, `optionality`, `bridging`
(the same after replacing `String`, `[T]`, `Date`... by their Objective-C classes: there is no bridging yet) or `type`,
then a summary. Only types which exist in ApeKitten are compared. The macOS graphs are cached in
`build/swift-headers-diff/mac`.

## Not covered

Struct members and array parameters (edited by hand), `NS_UNAVAILABLE`, `NS_SWIFT_UI_ACTOR`, `String`/`NSString` and
collection bridging, `id` returns, `NoEscape`, `SwiftImportAsNonGeneric`, anything Apple has and ApeKitten does not declare.
