# runtime-apple: an Objective-C runtime for Apple's non-fragile ABI

The second runtime of ApeKitten, selected when building: `make RUNTIME=apple` (the default is `RUNTIME=gnustep`, the
runtime in `runtime/`). The sources of ApeKitten are the same; only the compiler flags and the runtime differ:

| | `RUNTIME=gnustep` | `RUNTIME=apple` |
|---|---|---|
| clang flags | `-fobjc-runtime=gnustep-2.0` | `-fobjc-runtime=macosx-10.12 -fno-constant-cfstrings -DCR_RUNTIME_APPLE=1` |
| runtime | `runtime/objc_runtime.c` | `runtime-apple/{objc_runtime,objc_arc,objc_image_init}.c` |
| headers | `-Iruntime` | `-Iruntime-apple` |
| output | `build/gtk$(GTK)` | `build/apple-gtk$(GTK)` |

```sh
./docker/dev.sh exec make GTK=3 RUNTIME=apple -j8 test
./docker/dev.sh exec make GTK=4 RUNTIME=apple -j8 test
./docker/dev.sh exec xvfb-run -a ./build/apple-gtk3/kitchen-sink
```

Shared with the gnustep runtime, not copied: `runtime/objc_msgSend_{aarch64,x86_64}.S` (compiled with `-DOBJC_SUPER2`
for `objc_msgSendSuper2`) and `runtime/dispatch_glib_bridge.c`. The Swift interop of this runtime is
`swift_interop.c` and `swift_object.m` here (see "Swift classes" below and `swift/README.md`).

## What clang emits

With `-fobjc-runtime=macosx` clang emits the classes as plain static data (the layout of Apple's `objc4`), no
initialization code. The data is in ELF sections named `objc_classlist`, `objc_nlclslist` (classes with `+load`),
`objc_catlist`, `objc_nlcatlist`, `objc_protolist`, `objc_selrefs`, `objc_classrefs`, ... Their names are valid C
identifiers, so the linker defines `__start_<section>` and `__stop_<section>` for each link unit.
`objc_image_init.c` has a constructor (priority 101) which passes the ranges of its own link unit to
`_objc_map_images`; a shared library (a plugin) which is linked with this file registers itself the same way when it
is loaded. The runtime has no state which a constructor has to initialize, so the order of the constructors of
several images does not matter. The only undefined data symbol is `_objc_empty_cache`, defined in `objc_runtime.c`.

## What the runtime does

- **Selectors.** `SEL` is the address of the uniqued name (`sel_registerName` interns the string in a hash table).
  The names in the method lists and the `objc_selrefs` entries of an image are plain C strings; at load they are
  replaced in place by the interned pointers (the sections are writable), so the lookup compares pointers.
- **Realization** (`_objc_map_images`). The `class_ro_t*` in `objc_class.bits` is replaced by a `class_rw_t*` (bit 2
  marks a realized class; bits 0 and 1 are kept for Swift), the superclass and the metaclass first. The rw part holds
  the method lists to search (categories first, the latest first), the protocol lists and the state (`+initialize`
  done, `+load` done). Class names go into a hash table. Categories add their instance methods to the class, their
  class methods to the metaclass and their protocols. Then `+load` is called: for the classes of `objc_nlclslist`
  (the superclass first, only a `+load` which the class itself defines), then for the categories of `objc_nlcatlist`.
- **Non-fragile ivars.** The code of a subclass is compiled against the size of the superclass which its `@interface`
  shows. When the superclass has more ivars (declared in its `@implementation`, as in most AppKit classes of
  ApeKitten), the runtime slides the ivars of the subclass at realization: it adds the difference, rounded up
  to a multiple of the largest alignment among them, to the offset variables (`OBJC_IVAR_$_Class.name`, in read-only
  memory on ELF, so their page is made writable with `mprotect`), `instanceStart` and `instanceSize`. Ivar
  layout bitmaps are not used (ARC releases ivars in `.cxx_destruct`).
- **Dispatch.** `objc_msgSend` (assembly, shared) calls `objc_runtime_lookup(self, sel)`: a global direct-mapped
  method cache (a sequence number per entry; the writers hold the runtime lock, the readers none), then the walk of
  the class chain. A class which is not initialized gets only the slow path, which calls `+initialize` (the
  superclass first, only the `+initialize` which the class itself defines, the flag is set before the call) and fills
  the cache afterwards. The cache is flushed when a method or category is added. `objc_msgSendSuper` and
  `objc_msgSendSuper2` (the one clang calls: the lookup starts at the superclass of the class where the calling method
  is defined) have lookup functions of their own. An unrecognized selector prints
  `[objc_runtime] unrecognized selector '...' sent to class '...'` and aborts.
- **Runtime classes.** `objc_allocateClassPair` / `class_addMethod` / `objc_registerClassPair` make classes with
  their own `class_ro_t`/`class_rw_t` (no `+initialize` is sent to them, like in `runtime/`).
- **Instances.** `class_createInstance` allocates `instanceSize + extra` zeroed bytes and registers the object in the
  reference count side table (`objc_arc.c`, the design of `runtime/objc_runtime.c`: objects made by
  `class_createInstance` are counted, static objects, classes and the constant strings are immortal).
  `object_dispose` runs the `.cxx_destruct` of every class from the object's class to the root, then frees.
- **ARC and blocks.** `objc_retain`/`release`/`autorelease*`/`storeStrong`, autorelease pools (per thread), zeroing
  weak references, `objc_retainBlock` and the interop with libBlocksRuntime, `objc_sync_enter/exit`,
  `objc_enumerationMutation`, the property helpers `objc_getProperty` / `objc_setProperty` (the Apple signatures)
  and `objc_setProperty_{atomic,nonatomic}[_copy]`, `objc_copyStruct`, and the entry points `objc_alloc`,
  `objc_alloc_init`, `objc_allocWithZone`, `objc_opt_new`, `objc_opt_self`, `objc_opt_class`,
  `objc_opt_isKindOfClass`, `objc_opt_respondsToSelector`. `__objc_personality_v0` is a stub (no `@try`),
  `objc_terminate` (clang refers to it in the cleanup code of C arrays of objects) aborts.

## Swift classes

`swiftc` (stock toolchain, `-enable-objc-interop`) emits a class which derives from an Objective-C class in the same
format as clang: static `class_ro_t`, `objc_classlist`, `objc_selrefs`, `objc_superrefs`. The runtime registers it
like any other class. What had to be added (the evidence and the reasons are in `swift/README.md`):

- **Bits 0 and 1 of `objc_class.bits`** (the Swift flags) are kept at realization (they were lost before).
- **Allocation and counting.** Swift allocates with `objc_allocWithZone` (`objc_runtime.c`: `+allocWithZone:` if the
  class has one, else `+alloc`), which ends in `class_createInstance` with `ro->instanceSize`: the size includes the
  stored properties. The objects are counted in the side table by `objc_retain`/`objc_release` (the compiler uses them
  for every class with an Objective-C ancestor); `deinit` runs from the `-dealloc` which swiftc adds to the class.
- **Ivar sliding** also moves the Swift field offsets: swiftc lists the stored properties in the ivar list with the
  offset variable `$s...Wvd`, so a Swift subclass of a class with hidden ivars (`NSMutableArray`) works.
- **Swift metadata layout (`swift_fix_class_metadata`).** `libswiftCore.so` of the Linux toolchain has no Objective-C
  support and reads class metadata in the layout without `cache`, `vtable` and `bits` (flags at +16, Description at
  +40), while the compiler emits the layout with interop (flags at +40, Description at +64). For a Swift class the
  runtime clears the cache field and copies the Description to +40. The Swift runtime also walks up the superclass
  chain (conformances, casts), and the Objective-C class at its end has no Swift metadata after the five words of
  `struct objc_class`: the field `superclass` of such a class holds a stand-in (a block with a null superclass and an
  empty class descriptor); the real one is `rw->objc_super`, `super_of()` in the runtime and `_objc_super_of()` outside.
  Use these, not the field, for a class that may be a Swift class.
- **Instances of Swift classes without an Objective-C ancestor** have `_TtCs12_SwiftObject` as their root
  (`swift_object.m`) and the Swift header; `objc_retain` and `objc_release` find them by the root and call
  `swift_retain`/`swift_release` (weak references: a program without Swift is not affected).
- **`swift_interop.c`**: `swift_unknownObject{Retain,Release}[_n]`, `swift_getObjCClassMetadata` (with the value witness
  table before the wrapper) and `swift_getObjCClassFromMetadata`, `swift_isaMask`, the value witness table of an
  object of unknown kind (`$sBOWV`, the one of libswiftCore retains with `swift_retain`, which would count in the
  header of the object, where the ivars are) and `_bridgeAnythingToObjectiveC` (the standard library function, which
  casts through protocols and crashes on the layout above).

## Foundation under `CR_RUNTIME_APPLE`

- `@"..."` is compiled to `{ isa, const char *bytes, int length }` and needs an `@interface NSConstantString` visible
  wherever a literal is used: `ApeKitten/Foundation/NSString.h` declares it (ivars `_data`, `_length`),
  `Foundation.m` implements it. The bytes are UTF-8 and `length` is the number of **bytes**: for a literal with
  characters beyond ASCII (`@"Ready - click"` with an em dash) `-length` is greater than the number of characters, as
  it is for strings from `stringWithUTF8String:` in `Foundation.m` (`_NSHeapString`). The 8 such literals of the
  sources only get displayed, none is measured or indexed by character.
- No tagged-pointer strings (`_NSTinyString` is gnustep specific).
- clang compiles `@[]` and `@{}` (empty literals) to loads of the globals `__NSArray0__` and `__NSDictionary0__`;
  `NSCollections.m` defines them (constructor priority 110, after the registration of the classes).

## Limits

- `class_getMethodImplementation` returns `NULL` for an unknown selector (Apple returns a forwarding stub): the
  same as `runtime/` does.
- Only built and tested on aarch64. The x86_64 lookup functions (`_stret` variants) are written but have not been
  compiled or run.
- Relative method lists (`entsizeAndFlags & 0x80000000`, emitted by newer Apple toolchains for arm64) abort at load;
  the clang used here does not emit them. No class properties/protocol method introspection API, no `Protocol`
  class (the `isa` of a protocol object is not set), no forwarding (`forwardInvocation:`), no exceptions (`@try`).
- A shared library which is unloaded again is not supported (nothing is unregistered).
- The runtime lock is a plain mutex held in the slow paths; the fast path of a message (cache hit) takes no lock.
