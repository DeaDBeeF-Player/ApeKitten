/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The data structures which clang emits for Apple's non-fragile ABI (-fobjc-runtime=macosx), and the interfaces
 * between the files of this runtime. See README.md.
 */
#ifndef APEKITTEN_APPLE_OBJC_PRIVATE_H
#define APEKITTEN_APPLE_OBJC_PRIVATE_H

#include <objc/runtime.h>
#include <stdint.h>

struct objc_object {
    Class isa;
};

/* The class as clang emits it. bits holds the class_ro_t * until the class is realized, then the class_rw * with
 * RW_REALIZED_BIT set. Bits 0 and 1 are kept for the Swift flags. */
struct objc_class {
    Class isa;
    Class superclass;
    void *cache;
    void *vtable;
    uintptr_t bits;
};

#define RW_REALIZED_BIT ((uintptr_t)4)
#define CLASS_BITS_MASK ((uintptr_t)7)

typedef struct {
    const char *name;
    const char *types;
    IMP imp;
} method_t;

/* entsizeAndFlags: the size of an entry in the bits above the two flag bits (the relative method lists of
 * Apple's newer toolchains, 0x80000000, are not emitted by the clang this is built with) */
typedef struct {
    uint32_t entsizeAndFlags;
    uint32_t count;
} method_list_t;

#define ML_UNIQUED 1u /* set by this runtime: the names are selectors */

typedef struct objc_protocol protocol_t;

typedef struct {
    uintptr_t count;
    protocol_t *list[];
} protocol_list_t;

/* The beginning of the protocol_t emitted by clang (more fields follow) */
struct objc_protocol {
    Class isa;
    const char *name;
    protocol_list_t *protocols;
};

typedef struct {
    int32_t *offset; /* the variable OBJC_IVAR_$_Class.name which the code of the methods loads */
    const char *name;
    const char *type;
    uint32_t alignment_raw; /* log2 of the alignment, or -1 */
    uint32_t size;
} ivar_t;

typedef struct {
    uint32_t entsizeAndFlags;
    uint32_t count;
    /* ivar_t[] */
} ivar_list_t;

typedef struct {
    uint32_t flags;
    uint32_t instanceStart;
    uint32_t instanceSize;
    uint32_t reserved;
    const uint8_t *ivarLayout;
    const char *name;
    method_list_t *baseMethods;
    protocol_list_t *baseProtocols;
    ivar_list_t *ivars;
    const uint8_t *weakIvarLayout;
    const void *baseProperties;
} class_ro_t;

#define RO_META 1u
#define RO_ROOT 2u

typedef struct {
    const char *name;
    Class cls;
    method_list_t *instanceMethods;
    method_list_t *classMethods;
    protocol_list_t *protocols;
    const void *instanceProperties;
    const void *classProperties;
    uint32_t size;
} category_t;

#define RW_META 1u
#define RW_INITIALIZED 2u
#define RW_LOADED 4u
#define RW_DYNAMIC 8u     /* made by objc_allocateClassPair */
#define RW_CONSTRUCTING 16u

typedef struct {
    const class_ro_t *ro;
    uint32_t flags;
    /* The method lists in the order of the search: the categories (the latest first), then the class's own */
    method_list_t **methods;
    uint32_t methodCount;
    uint32_t methodCap;
    protocol_list_t **protocols;
    uint32_t protocolCount;
    uint32_t protocolCap;
    /* A class which swiftc emitted and whose superclass is an Objective-C class: the real superclass. The field
     * superclass of the class holds a stand-in which the Swift runtime can read (see swift_fix_class_metadata) */
    Class objc_super;
} class_rw_t;

/* The sections of one image (the program or a loaded shared library) which hold the emitted data */
struct objc_image_ranges {
    Class *classlist_start, *classlist_stop;
    Class *nlclslist_start, *nlclslist_stop;
    category_t **catlist_start, **catlist_stop;
    category_t **nlcatlist_start, **nlcatlist_stop;
    SEL *selrefs_start, *selrefs_stop;
};

/* objc_runtime.c: registers the classes, categories and selectors of an image and calls +load */
void _objc_map_images(const struct objc_image_ranges *ranges);

/* The superclass in the sense of the Objective-C runtime: use this, not the field superclass, of a Swift class */
Class _objc_super_of(Class cls);

/* The interface of objc_runtime.c for objc_arc.c */
IMP _objc_find_method_imp(Class cls, SEL sel);
void _objc_run_cxx_destruct(id obj);

/* objc_arc.c: the reference count table and the weak references */
void _objc_arc_track(id obj);
void _objc_arc_untrack(id obj);
BOOL _objc_is_block(id obj);
id _objc_block_copy_imp(id self, SEL cmd);

/* The lookup and the dispatch entry points, called by the assembly trampolines */
extern id objc_msgSend(id, SEL, ...);

#endif /* APEKITTEN_APPLE_OBJC_PRIVATE_H */
