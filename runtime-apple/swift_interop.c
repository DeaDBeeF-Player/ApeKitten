/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What Swift code compiled with -enable-objc-interop expects from the Objective-C runtime and from the Swift
 * runtime, on a platform where the Swift runtime has no Objective-C support (Linux). See swift/README.md.
 * objc_opt_self, objc_alloc and objc_allocWithZone are in objc_runtime.c, the selector references are fixed by
 * _objc_map_images.
 */
#define _GNU_SOURCE /* RTLD_NEXT */
#include "objc_private.h"

#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>

/* Retain and release of a reference of type AnyObject (an object which may be an Objective-C object). The Swift
 * runtime without Objective-C support does not export these: here objc_retain and objc_release count the object (in
 * the side table, or with swift_retain for an instance of a Swift class without an Objective-C ancestor). */
extern id objc_retain(id);
extern void objc_release(id);

void *swift_unknownObjectRetain(void *obj) {
    return (void *)objc_retain((id)obj);
}

void swift_unknownObjectRelease(void *obj) {
    objc_release((id)obj);
}

void *swift_unknownObjectRetain_n(void *obj, uint32_t n) {
    while (n--) {
        objc_retain((id)obj);
    }
    return obj;
}

void swift_unknownObjectRelease_n(void *obj, uint32_t n) {
    while (n--) {
        objc_release((id)obj);
    }
}

void *swift_nonatomic_unknownObjectRetain(void *obj) {
    return swift_unknownObjectRetain(obj);
}

void swift_nonatomic_unknownObjectRelease(void *obj) {
    swift_unknownObjectRelease(obj);
}

void *swift_nonatomic_unknownObjectRetain_n(void *obj, uint32_t n) {
    return swift_unknownObjectRetain_n(obj, n);
}

void swift_nonatomic_unknownObjectRelease_n(void *obj, uint32_t n) {
    swift_unknownObjectRelease_n(obj, n);
}

/* The value witness table of Builtin.UnknownObject ($sBOWV): the operations which generic code, and the existential
 * containers (`Any`), use to copy and destroy a reference to an object whose class has an Objective-C ancestor. The
 * compiler puts its address into the metadata of such a class, instead of the table of a native Swift object
 * ($sBoWV). The table in libswiftCore.so (built without Objective-C support) retains and releases with swift_retain
 * and swift_release, which would count in the header of the object, where this runtime has the ivars; so the program
 * defines the table (it comes first) with the operations of objc_arc.c. The size, the flags and the two functions for
 * the extra inhabitants are those of the table in libswiftCore.so. */
typedef void *(*vw_function)();

struct value_witness_table {
    vw_function init_buffer_with_copy_of_buffer;
    vw_function destroy;
    vw_function init_with_copy;
    vw_function assign_with_copy;
    vw_function init_with_take;
    vw_function assign_with_take;
    vw_function get_enum_tag_single_payload;
    vw_function store_enum_tag_single_payload;
    uintptr_t size;
    uintptr_t stride;
    uint32_t flags;
    uint32_t extra_inhabitant_count;
};

static void *vw_init_with_copy(id *dest, id *src, const void *type) {
    (void)type;
    *dest = objc_retain(*src);
    return dest;
}

static void *vw_destroy(id *obj, const void *type) {
    (void)type;
    objc_release(*obj);
    return NULL;
}

static void *vw_assign_with_copy(id *dest, id *src, const void *type) {
    (void)type;
    id old = *dest;
    *dest = objc_retain(*src);
    objc_release(old);
    return dest;
}

static void *vw_init_with_take(id *dest, id *src, const void *type) {
    (void)type;
    *dest = *src;
    return dest;
}

static void *vw_assign_with_take(id *dest, id *src, const void *type) {
    (void)type;
    id old = *dest;
    *dest = *src;
    objc_release(old);
    return dest;
}

struct value_witness_table unknown_object_vwt __asm__("$sBOWV");

__attribute__((constructor(101))) static void swift_interop_init_unknown_object_vwt(void) {
    const struct value_witness_table *native = dlsym(RTLD_NEXT, "$sBOWV");
    if (!native) {
        return; /* a program without Swift */
    }
    unknown_object_vwt = *native;
    unknown_object_vwt.init_buffer_with_copy_of_buffer = (vw_function)vw_init_with_copy;
    unknown_object_vwt.destroy = (vw_function)vw_destroy;
    unknown_object_vwt.init_with_copy = (vw_function)vw_init_with_copy;
    unknown_object_vwt.assign_with_copy = (vw_function)vw_assign_with_copy;
    unknown_object_vwt.init_with_take = (vw_function)vw_init_with_take;
    unknown_object_vwt.assign_with_take = (vw_function)vw_assign_with_take;
}

/* Swift passes an Objective-C `id` argument as `Any?` and converts it with the standard library function
 *   func _bridgeAnythingToObjectiveC<T>(_ x: T) -> AnyObject
 * whose code asks the Swift runtime to cast the value to protocols, and that walks the class metadata with the layout
 * of a runtime built without Objective-C support (the Description at offset 40; a class compiled with interop has
 * the fields of struct objc_class there): it crashes for an instance of a Swift subclass of an Objective-C class.
 * This definition in the program replaces the one of libswiftCore.so (the program's symbols come first) for the
 * values that can be objects; the result is owned (+1). Other values (a struct, an enum, a String) are not bridged:
 * the result is nil. T is the metadata of the static type of the value; the value is passed by address. */
#define METADATA_KIND_OPTIONAL 0x202
#define METADATA_KIND_EXISTENTIAL 0x303
#define METADATA_KIND_OBJC_CLASS_WRAPPER 0x305
#define METADATA_KIND_MAX_NONCLASS 0x7FF

void *swift_bridge_anything_to_objc(const void *value, const uintptr_t *type)
    __asm__("$ss27_bridgeAnythingToObjectiveCyyXlxlF");

void *swift_bridge_anything_to_objc(const void *value, const uintptr_t *type) {
    uintptr_t kind = type[0];
    if (kind == METADATA_KIND_OPTIONAL) {
        /* the payload type is the generic argument (after the kind and the description). Only the payloads whose
         * `none` is a null first word are handled: a class and AnyObject (the null pointer), Any (no dynamic type) */
        const uintptr_t *payload = (const uintptr_t *)type[2];
        uintptr_t payload_kind = payload[0];
        if (payload_kind == METADATA_KIND_EXISTENTIAL && (payload[1] & 0x80000000u)) {
            if (!((const uintptr_t *)value)[3]) {
                return NULL;
            }
        } else if (!*(const uintptr_t *)value) {
            return NULL;
        }
        return swift_bridge_anything_to_objc(value, payload);
    }
    if (kind > METADATA_KIND_MAX_NONCLASS || kind == METADATA_KIND_OBJC_CLASS_WRAPPER) {
        /* a class (Swift or Objective-C): the value is the reference */
        return (void *)objc_retain(*(id const *)value);
    }
    if (kind == METADATA_KIND_EXISTENTIAL) {
        uint32_t flags = (uint32_t)type[1];
        if (!(flags & 0x80000000u)) {
            /* a class-bounded existential (AnyObject, a class protocol): the reference, then the witness tables */
            return (void *)objc_retain(*(id const *)value);
        }
        /* an opaque existential (Any): a buffer of 3 words, then the metadata of the dynamic type */
        const uintptr_t *container = value;
        const uintptr_t *dynamic_type = (const uintptr_t *)container[3];
        if (dynamic_type) {
            uintptr_t dynamic_kind = dynamic_type[0];
            if (dynamic_kind > METADATA_KIND_MAX_NONCLASS || dynamic_kind == METADATA_KIND_OBJC_CLASS_WRAPPER) {
                return (void *)objc_retain((id)container[0]);
            }
        }
    }
    return NULL;
}

/* The mask which compiled code applies to the isa of an object to get its class (the Swift runtime of Apple's arm64
 * platforms has one; the isa of an object is the class pointer here). */
uintptr_t swift_isaMask = ~(uintptr_t)0;

/* The Swift metadata of an Objective-C class: Swift does not use the class itself but a wrapper (a kind, and the
 * class), which is the same for every request of the same class. MetadataKind::ObjCClassWrapper is 0x305. */
typedef struct {
    uintptr_t kind;
    Class cls;
} ObjCClassWrapper;

enum { kObjCClassWrapperKind = 0x305 };

static pthread_mutex_t g_wrapper_lock = PTHREAD_MUTEX_INITIALIZER;
static ObjCClassWrapper **g_wrappers;
static size_t g_wrapper_count;
static size_t g_wrapper_capacity;

const void *swift_getObjCClassMetadata(Class cls) {
    if (!cls) {
        return NULL;
    }
    ObjCClassWrapper *found = NULL;
    pthread_mutex_lock(&g_wrapper_lock);
    for (size_t i = 0; i < g_wrapper_count; i++) {
        if (g_wrappers[i]->cls == cls) {
            found = g_wrappers[i];
            break;
        }
    }
    if (!found) {
        /* (out of memory ends the program, as everywhere else in the runtime) */
        if (g_wrapper_count == g_wrapper_capacity) {
            size_t capacity = g_wrapper_capacity ? g_wrapper_capacity * 2 : 64;
            ObjCClassWrapper **wrappers = realloc(g_wrappers, capacity * sizeof(*g_wrappers));
            if (!wrappers) {
                abort();
            }
            g_wrappers = wrappers;
            g_wrapper_capacity = capacity;
        }
        /* the word before the metadata is its value witness table: the one of an object reference of unknown kind,
         * which every `Any` that holds an Objective-C object goes through */
        const void **memory = calloc(1 + sizeof(*found) / sizeof(void *), sizeof(void *));
        if (!memory) {
            abort();
        }
        memory[0] = &unknown_object_vwt;
        found = (ObjCClassWrapper *)(memory + 1);
        found->kind = kObjCClassWrapperKind;
        found->cls = cls;
        g_wrappers[g_wrapper_count++] = found;
    }
    pthread_mutex_unlock(&g_wrapper_lock);
    return found;
}

Class swift_getObjCClassFromMetadata(const void *metadata) {
    const ObjCClassWrapper *wrapper = metadata;
    return wrapper ? wrapper->cls : NULL;
}
