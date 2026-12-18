# swift-apinotes

Makes the Swift importer see ApeKitten's Foundation and AppKit the way it sees Apple's, without annotating ApeKitten's
headers: the API notes (`swift/modules/<Module>.apinotes`: nullability, Swift names, enum kinds) are generated from the
real SDK headers on macOS. Python 3 standard library only (3.9 or newer); run it with `python3 -I`.

**The generator reads the Xcode SDK installed on the machine** (headers, and the `.apinotes` files which the SDK ships
for Foundation, AppKit and ObjectiveC). The output contains only facts (names, selectors, nullability, enum kinds);
no text, comment or documentation of the headers is copied into the repository.

## Files

| file | what |
|---|---|
| `tools/swift-apinotes/gen_apinotes.py` | the generator (needs macOS, Xcode, `clang`), and the merge step (needs nothing) |
| `tools/swift-apinotes/diff_interface.py` | compares the Swift interface of AppKit/Foundation on macOS and in the Swift container |
| `swift/modules/generated/<Module>.apinotes` | generator output, nothing hand-written |
| `swift/modules/<Module>.overrides.yaml` | the hand-written exceptions (the only file to edit) |
| `swift/modules/<Module>.apinotes` | merge of the two: the file clang reads (it takes one file per module, named like the module, next to `module.modulemap`) |
| `build/swift-apinotes-report.txt` | coverage report of the last run (not in git) |

## Regenerate

```
python3 -I tools/swift-apinotes/gen_apinotes.py           # on macOS: reads the SDK (xcrun --show-sdk-path), writes generated/ and the merged files
python3 -I tools/swift-apinotes/gen_apinotes.py --merge   # only the merge of generated/ and *.overrides.yaml (no SDK, no clang)
python3 -I tools/swift-apinotes/gen_apinotes.py --check   # exit 1 if the merged files are stale
```

`make swift-apinotes-check` runs `--check` (also in the container, python3 is there); `swift-test` depends on it. The
Swift module cache does not notice a changed `.apinotes`: the Makefile empties it when one of the merged files is newer
(`swift/modules/*.apinotes`).

## How it works

1. `clang -fsyntax-only -Xclang -ast-dump` over `#import <Foundation/Foundation.h>` and `<AppKit/AppKit.h>` of the SDK
   (with the availability macros emptied, otherwise clang prints a type which such a macro qualifies without its
   nullability), and over `<AppKit/AppKit.h>` of ApeKitten with the flags of the Makefile (`-IApeKitten -Iruntime-apple
   -fobjc-arc -DCR_RUNTIME_APPLE=1 ...`). The text dump is used, not the JSON one: only the text dump prints the
   argument of `swift_name` and the enum extensibility. Types in the dump carry `_Nonnull`/`_Nullable` also where they
   come from `NS_ASSUME_NONNULL`.
2. The notes of the SDK (`Foundation.apinotes`, `AppKit.apinotes`, `ObjectiveC.apinotes`) are read with a small YAML
   reader; they are where almost all Swift names come from (`constraint(equalTo:)`, `NSView.noIntrinsicMetric`, ...),
   and enum kinds, `Availability: nonswift`, `SwiftPrivate`, `SwiftWrapper`, `DesignatedInit`. Entries for Swift versions
   other than the current one are ignored.
3. ApeKitten's declarations are matched with Apple's by name: class, protocol, selector and kind (`+`/`-`), property
   (a property is also matched with getter/setter methods of the other header and the other way round), enum, typedef,
   global, function. A member which is not found in the class is looked up in the superclasses and in the protocols of
   the class and its superclasses. What exists only in Apple's headers is counted and listed in the report (the API
   coverage gap), not emitted. What exists only in ApeKitten is listed too.
4. For each matched declaration the entry is built from Apple's header (nullability of the return value, the parameters
   and the property type; `swift_name`, `swift_private`, `NS_DESIGNATED_INITIALIZER`) overridden by Apple's notes; the
   nullability of a non-pointer type is `S`; `EnumKind` is `NSEnum`/`NSClosedEnum`/`NSOptions` from the extensibility
   and flag attributes of the enum, or from Apple's notes (`EnumKind: none`).
5. The output is sorted and written in a fixed key order: the diff of a regeneration is small. The overrides are merged
   over it (same key: the field of the override wins; `Omit: true` removes a generated entry).

Not emitted on purpose: a `SwiftName` which nests a name into a type that ApeKitten does not have
(`NSEvent.SpecialKey.home.rawValue`, `NumberFormatter.Style` when there is no `NSNumberFormatter`), `self:`/`getter:`
names of functions, `Nullability: N` of a `weak` property (clang rejects it), `NoEscape`, class generics
(`SwiftImportAsNonGeneric`), versioned (`SwiftVersions`) entries.

## What the importer does with a wrong note

Tested with clang of the Swift 6.4.4 toolchain (an entry that cannot match is simply ignored): an unknown key is an error
(`unknown key 'SwiftNme'`, the module does not build), a class/selector/enum/global which does not exist is ignored without
a message, a `SwiftName` whose number of parameters differs from the selector is a warning (and ignored), `Nullability: N` on a
`weak` property is an error. So a note for something ApeKitten does not declare never hurts, and a typo in a key is
noticed; a typo in a selector is not (the report of the generator shows what was not matched).

## Overrides

`swift/modules/<Module>.overrides.yaml` has the same format as an `.apinotes` file. Examples are in the files: the
`NSWindowStyleMask` struct wrapper, `SwiftPrivate` for `sharedApplication` and `NSWindow.title` (their Swift form is in
`swift/overlay/AppKit`), `NSApp` non-optional. After editing run `gen_apinotes.py --merge`.

## diff_interface.py

```
python3 -I tools/swift-apinotes/diff_interface.py --output build/swift-apinotes-diff-after.txt [--list-missing] [--no-build] [--refresh-mac]
```

Dumps the Swift interface of the modules as symbol graphs: on macOS with `xcrun swift-symbolgraph-extract`, on Linux
with `make swift-symbolgraph` in the Swift container (`docker/swift-dev.sh`; `swift-symbolgraph-extract` of the Linux
toolchain cannot enable the Objective-C interop, so the Makefile compiles the overlay once more with
`-emit-symbol-graph`). The members are matched by USR (`c:objc(cs)NSView(im)addSubview:`), else by the Swift path, and the
declarations are compared as text without attributes: per type the members which differ are printed with the category
`name`, `kind`, `optionality`, `bridging` (the same after replacing `String`, `[T]`, `Date`... by their Objective-C
classes: there is no bridging yet) or `type`, then a summary. Only types which exist in ApeKitten are compared. The
macOS graphs are cached in `build/swift-apinotes-diff/mac`.

## Not covered

`String`/`NSString` and collection bridging, `id` returns, anything of AppKit/Foundation which ApeKitten does not declare
(see the report), `NoEscape`, `SwiftImportAsNonGeneric`, `NS_REFINED_FOR_SWIFT` on declarations that Apple's notes do not
mention (it is read from the header when the dump shows it), declaration differences that are not notes (a parameter
declared as `NSInteger` where Apple has an enum, a property without `getter=isFoo`, a missing method), the
`NSObject` category methods of `NSObject` protocols which ApeKitten declares differently.
