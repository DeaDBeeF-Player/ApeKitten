/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * What Swift code compiled with -enable-objc-interop expects from the Objective-C runtime and from the Swift
 * runtime, on a platform where the Swift runtime has no Objective-C support (Linux): the objc_opt_* and
 * objc_alloc* entry points of objc4, and the functions which turn an Objective-C class into Swift type metadata and
 * back. See swift/README.md.
 */
#include <objc/runtime.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>

extern id objc_msgSend(id, SEL, ...);

/* The Swift runtime of the Linux toolchain does not export these two (the overlay of the module ObjectiveC uses them
 * for the conversion of an `AnyObject`): every object is counted by this runtime. */
extern id objc_retain(id);
extern void objc_release(id);

void *swift_unknownObjectRetain(void *obj) {
    return (void *)objc_retain((id)obj);
}

void swift_unknownObjectRelease(void *obj) {
    objc_release((id)obj);
}

id objc_opt_self(id obj) {
    return obj;
}

id objc_alloc(Class cls) {
    return ((id (*)(id, SEL))objc_msgSend)((id)cls, sel_registerName("alloc"));
}

/* ApeKitten has no zones: +allocWithZone: is +alloc unless a class implements it. */
id objc_allocWithZone(Class cls) {
    SEL zone_sel = sel_registerName("allocWithZone:");
    if (class_respondsToSelector(object_getClass((id)cls), zone_sel)) {
        return ((id (*)(id, SEL, void *))objc_msgSend)((id)cls, zone_sel, NULL);
    }
    return objc_alloc(cls);
}

/* Swift code refers to a selector as Apple's runtime represents it: the section objc_selrefs holds pointers to the
 * names, which the runtime is meant to replace with the selectors when the image is loaded. Here a SEL is not a
 * name, so replace them before main. The linker defines the start and stop symbols of a section whose name is a C
 * identifier; both are null when no Swift code with interop is linked. */
extern const char *__start_objc_selrefs[] __attribute__((weak, visibility("hidden")));
extern const char *__stop_objc_selrefs[] __attribute__((weak, visibility("hidden")));

__attribute__((constructor)) static void swift_interop_register_selector_refs(void) {
    for (const char **ref = __start_objc_selrefs; ref && ref < __stop_objc_selrefs; ref++) {
        *(SEL *)ref = sel_registerName(*ref);
    }
}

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
        found = calloc(1, sizeof(*found));
        if (!found) {
            abort();
        }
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
