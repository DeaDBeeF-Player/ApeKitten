/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The ARC support of the Apple runtime: the reference counts (a side table of the objects made by
 * class_createInstance; static objects, classes and constant strings are immortal), the autorelease pools,
 * zeroing weak references, the interop with libBlocksRuntime, the property accessors which clang calls, and
 * @synchronized. The same design as runtime/objc_runtime.c, without the tagged pointers.
 */

#include "objc_private.h"

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* --- Blocks runtime interop (libBlocksRuntime) --- */

extern void *_NSConcreteMallocBlock[];
extern void *_NSConcreteStackBlock[];
extern void *_NSConcreteGlobalBlock[];
extern void *_Block_copy(const void *aBlock);
extern void _Block_release(const void *aBlock);

static inline BOOL is_malloc_block(id obj) {
    return obj && obj->isa == (Class)_NSConcreteMallocBlock;
}

static inline BOOL is_stack_block(id obj) {
    return obj && obj->isa == (Class)_NSConcreteStackBlock;
}

BOOL _objc_is_block(id obj) {
    return obj && (obj->isa == (Class)_NSConcreteMallocBlock || obj->isa == (Class)_NSConcreteStackBlock ||
                   obj->isa == (Class)_NSConcreteGlobalBlock);
}

/* [block copy] */
id _objc_block_copy_imp(id self, SEL cmd) {
    (void)cmd;
    return (id)_Block_copy((const void *)self);
}

/* --- The side table: reference counts and zeroing weak references --- */

typedef struct {
    id obj;
    intptr_t refcount; /* 0 = deallocating, >0 = live */
    uint8_t state;     /* 0 = empty, 1 = occupied, 2 = tombstone */
} RefEntry;

typedef struct {
    id *location;
    id target;
} WeakEntry;

static pthread_mutex_t g_arc_lock = PTHREAD_MUTEX_INITIALIZER;
static RefEntry *g_ref_table = NULL;
static size_t g_ref_cap = 0;
static size_t g_ref_count = 0;

static WeakEntry *g_weak_entries = NULL;
static size_t g_weak_count = 0;
static size_t g_weak_cap = 0;

static size_t hash_ptr(id obj) {
    uintptr_t x = (uintptr_t)obj >> 3;
    x ^= x >> 33;
    x *= 0xff51afd7ed558ccdULL;
    x ^= x >> 33;
    x *= 0xc4ceb9fe1a85ec53ULL;
    x ^= x >> 33;
    return (size_t)x;
}

static void ref_table_grow(size_t new_cap) {
    RefEntry *new_table = (RefEntry *)calloc(new_cap, sizeof(RefEntry));
    if (!new_table) {
        abort();
    }
    size_t mask = new_cap - 1;
    for (size_t i = 0; i < g_ref_cap; i++) {
        if (g_ref_table[i].state == 1) {
            size_t idx = hash_ptr(g_ref_table[i].obj) & mask;
            while (new_table[idx].state == 1) {
                idx = (idx + 1) & mask;
            }
            new_table[idx] = g_ref_table[i];
        }
    }
    free(g_ref_table);
    g_ref_table = new_table;
    g_ref_cap = new_cap;
}

static RefEntry *ref_table_find(id obj) {
    if (g_ref_cap == 0) {
        return NULL;
    }
    size_t mask = g_ref_cap - 1;
    size_t idx = hash_ptr(obj) & mask;
    for (size_t i = 0; i < g_ref_cap; i++) {
        RefEntry *e = &g_ref_table[idx];
        if (e->state == 0) {
            return NULL;
        }
        if (e->state == 1 && e->obj == obj) {
            return e;
        }
        idx = (idx + 1) & mask;
    }
    return NULL;
}

static void ref_table_insert(id obj) {
    if (g_ref_cap == 0 || (g_ref_count + 1) * 10 >= g_ref_cap * 7) {
        ref_table_grow(g_ref_cap ? g_ref_cap * 2 : 256);
    }
    size_t mask = g_ref_cap - 1;
    size_t idx = hash_ptr(obj) & mask;
    size_t first_tombstone = (size_t)-1;
    for (size_t i = 0; i < g_ref_cap; i++) {
        RefEntry *e = &g_ref_table[idx];
        if (e->state == 0) {
            RefEntry *dst = (first_tombstone != (size_t)-1) ? &g_ref_table[first_tombstone] : e;
            dst->obj = obj;
            dst->refcount = 1;
            dst->state = 1;
            g_ref_count++;
            return;
        }
        if (e->state == 2 && first_tombstone == (size_t)-1) {
            first_tombstone = idx;
        }
        idx = (idx + 1) & mask;
    }
}

static void weak_clear_for_target_locked(id target) {
    size_t out = 0;
    for (size_t i = 0; i < g_weak_count; i++) {
        if (g_weak_entries[i].target == target) {
            if (g_weak_entries[i].location) {
                *(g_weak_entries[i].location) = nil;
            }
        } else {
            g_weak_entries[out++] = g_weak_entries[i];
        }
    }
    g_weak_count = out;
}

static void weak_unregister_locked(id *location) {
    size_t out = 0;
    for (size_t i = 0; i < g_weak_count; i++) {
        if (g_weak_entries[i].location != location) {
            g_weak_entries[out++] = g_weak_entries[i];
        }
    }
    g_weak_count = out;
}

static void weak_register_locked(id *location, id target) {
    for (size_t i = 0; i < g_weak_count; i++) {
        if (g_weak_entries[i].location == location) {
            g_weak_entries[i].target = target;
            return;
        }
    }
    if (g_weak_count == g_weak_cap) {
        size_t new_cap = g_weak_cap ? g_weak_cap * 2 : 64;
        WeakEntry *next = (WeakEntry *)realloc(g_weak_entries, new_cap * sizeof(WeakEntry));
        if (!next) {
            abort();
        }
        g_weak_entries = next;
        g_weak_cap = new_cap;
    }
    g_weak_entries[g_weak_count].location = location;
    g_weak_entries[g_weak_count].target = target;
    g_weak_count++;
}

/* A new object (retain count 1) */
void _objc_arc_track(id obj) {
    pthread_mutex_lock(&g_arc_lock);
    ref_table_insert(obj);
    pthread_mutex_unlock(&g_arc_lock);
}

/* The object is freed: forget it, unless objc_release has done that already */
void _objc_arc_untrack(id obj) {
    pthread_mutex_lock(&g_arc_lock);
    RefEntry *e = ref_table_find(obj);
    if (e) {
        e->state = 2;
        g_ref_count--;
        weak_clear_for_target_locked(obj);
    }
    pthread_mutex_unlock(&g_arc_lock);
}

/* --- @synchronized (recursive per-object mutex table) --- */

typedef struct {
    id obj;
    pthread_mutex_t mutex;
} SyncEntry;

static pthread_mutex_t g_sync_table_lock = PTHREAD_MUTEX_INITIALIZER;
static SyncEntry **g_sync_entries = NULL;
static size_t g_sync_count = 0;
static size_t g_sync_cap = 0;

static pthread_mutex_t *sync_mutex_for_object(id obj) {
    pthread_mutex_lock(&g_sync_table_lock);
    for (size_t i = 0; i < g_sync_count; i++) {
        if (g_sync_entries[i]->obj == obj) {
            pthread_mutex_t *m = &g_sync_entries[i]->mutex;
            pthread_mutex_unlock(&g_sync_table_lock);
            return m;
        }
    }
    if (g_sync_count == g_sync_cap) {
        size_t new_cap = g_sync_cap ? g_sync_cap * 2 : 32;
        SyncEntry **next = (SyncEntry **)realloc(g_sync_entries, new_cap * sizeof(SyncEntry *));
        if (!next) {
            abort();
        }
        g_sync_entries = next;
        g_sync_cap = new_cap;
    }
    SyncEntry *entry = (SyncEntry *)malloc(sizeof(SyncEntry));
    if (!entry) {
        abort();
    }
    entry->obj = obj;
    pthread_mutexattr_t attr;
    pthread_mutexattr_init(&attr);
    pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
    pthread_mutex_init(&entry->mutex, &attr);
    pthread_mutexattr_destroy(&attr);
    g_sync_entries[g_sync_count++] = entry;
    pthread_mutex_t *m = &entry->mutex;
    pthread_mutex_unlock(&g_sync_table_lock);
    return m;
}

int objc_sync_enter(id obj) {
    if (!obj) {
        return 0;
    }
    return pthread_mutex_lock(sync_mutex_for_object(obj));
}

int objc_sync_exit(id obj) {
    if (!obj) {
        return 0;
    }
    return pthread_mutex_unlock(sync_mutex_for_object(obj));
}

/* --- ARC reference counting --- */

id objc_retainBlock(id obj) {
    if (!obj) {
        return nil;
    }
    return (id)_Block_copy((const void *)obj);
}

/* An instance of a Swift class which has no Objective-C ancestor (its root is _TtCs12_SwiftObject, swift_object.m): it
 * has the Swift header and is counted by the Swift runtime, not in the side table. Its class is a Swift class (bits 0
 * and 1 of the class, kept by the realization), which excludes everything else quickly. */
extern void *swift_retain(void *) __attribute__((weak));
extern void swift_release(void *) __attribute__((weak));
extern struct objc_class OBJC_CLASS_SwiftObject __asm__("OBJC_CLASS_$__TtCs12_SwiftObject");

static BOOL is_swift_native_object(id obj) {
    if (!swift_retain || !swift_release) {
        return NO; /* no Swift runtime in this program */
    }
    Class cls = obj->isa;
    if (!cls || !(cls->bits & 3)) {
        return NO;
    }
    for (; cls; cls = _objc_super_of(cls)) {
        if (cls == &OBJC_CLASS_SwiftObject) {
            return YES;
        }
    }
    return NO;
}

id objc_retain(id obj) {
    if (!obj) {
        return obj;
    }
    if (is_malloc_block(obj) || is_stack_block(obj)) {
        return (id)_Block_copy((const void *)obj);
    }
    pthread_mutex_lock(&g_arc_lock);
    RefEntry *e = ref_table_find(obj);
    if (e && e->refcount > 0) {
        e->refcount++;
    }
    pthread_mutex_unlock(&g_arc_lock);
    if (!e && is_swift_native_object(obj)) {
        swift_retain(obj);
    }
    return obj;
}

void objc_release(id obj) {
    if (!obj) {
        return;
    }
    if (is_malloc_block(obj)) {
        _Block_release((const void *)obj);
        return;
    }
    BOOL should_dealloc = NO;
    pthread_mutex_lock(&g_arc_lock);
    RefEntry *e = ref_table_find(obj);
    if (!e) {
        pthread_mutex_unlock(&g_arc_lock);
        if (is_swift_native_object(obj)) {
            swift_release(obj);
        }
        return;
    }
    if (e && e->refcount > 0) {
        e->refcount--;
        if (e->refcount == 0) {
            e->state = 2; /* tombstone */
            g_ref_count--;
            weak_clear_for_target_locked(obj);
            should_dealloc = YES;
        }
    }
    pthread_mutex_unlock(&g_arc_lock);

    if (should_dealloc) {
        static SEL dealloc_sel;
        if (!dealloc_sel) {
            dealloc_sel = sel_registerName("dealloc");
        }
        IMP imp = _objc_find_method_imp(obj->isa, dealloc_sel);
        if (imp) {
            ((void (*)(id, SEL))(void *)imp)(obj, dealloc_sel);
        } else {
            object_dispose(obj);
        }
    }
}

void objc_storeStrong(id *location, id obj) {
    if (!location) {
        return;
    }
    id prev = *location;
    if (prev == obj) {
        return;
    }
    /* objc_retain of a stack block gives the heap copy: that is what has to be stored */
    obj = objc_retain(obj);
    *location = obj;
    objc_release(prev);
}

/* --- Thread-local @autoreleasepool --- */

typedef struct {
    id *items;
    size_t count;
    size_t cap;
} AutoreleaseStack;

static _Thread_local AutoreleaseStack tls_pool = { NULL, 0, 0 };

static void pool_push_item(id item) {
    if (tls_pool.count == tls_pool.cap) {
        size_t new_cap = tls_pool.cap ? tls_pool.cap * 2 : 128;
        id *next = (id *)realloc(tls_pool.items, new_cap * sizeof(id));
        if (!next) {
            abort();
        }
        tls_pool.items = next;
        tls_pool.cap = new_cap;
    }
    tls_pool.items[tls_pool.count++] = item;
}

void *objc_autoreleasePoolPush(void) {
    size_t mark = tls_pool.count;
    pool_push_item(nil); /* sentinel */
    return (void *)(uintptr_t)(mark + 1);
}

void objc_autoreleasePoolPop(void *token) {
    if (!token) {
        return;
    }
    size_t mark = (size_t)((uintptr_t)token - 1);
    while (tls_pool.count > mark) {
        id obj = tls_pool.items[--tls_pool.count];
        if (obj) {
            objc_release(obj);
        }
    }
}

id objc_autorelease(id obj) {
    if (!obj) {
        return obj;
    }
    /* Only queue heap-tracked objects so static literals/classes don't bloat the pool. A heap block is not in the
       table (the Blocks runtime counts it), but it owns the +1 the pool has to give back. */
    if (is_malloc_block(obj)) {
        pool_push_item(obj);
        return obj;
    }
    pthread_mutex_lock(&g_arc_lock);
    BOOL tracked = (ref_table_find(obj) != NULL);
    pthread_mutex_unlock(&g_arc_lock);
    if (tracked) {
        pool_push_item(obj);
    }
    return obj;
}

id objc_retainAutorelease(id obj) {
    return objc_autorelease(objc_retain(obj));
}

id objc_retainAutoreleaseReturnValue(id obj) {
    return objc_autorelease(objc_retain(obj));
}

id objc_retainAutoreleasedReturnValue(id obj) {
    return objc_retain(obj);
}

/* The caller wants the value without a +1 of its own: the autorelease of the callee is what balances it */
id objc_unsafeClaimAutoreleasedReturnValue(id obj) {
    return obj;
}

id objc_autoreleaseReturnValue(id obj) {
    return objc_autorelease(obj);
}

/* --- Zeroing __weak references --- */

id objc_initWeak(id *location, id obj) {
    if (!location) {
        return nil;
    }
    if (!obj) {
        *location = nil;
        return nil;
    }
    pthread_mutex_lock(&g_arc_lock);
    RefEntry *e = ref_table_find(obj);
    if (e) {
        if (e->refcount > 0) {
            *location = obj;
            weak_register_locked(location, obj);
        } else {
            *location = nil;
            obj = nil;
        }
    } else {
        /* Static/immortal object */
        *location = obj;
    }
    pthread_mutex_unlock(&g_arc_lock);
    return obj;
}

id objc_storeWeak(id *location, id obj) {
    if (!location) {
        return nil;
    }
    pthread_mutex_lock(&g_arc_lock);
    weak_unregister_locked(location);
    if (!obj) {
        *location = nil;
    } else {
        RefEntry *e = ref_table_find(obj);
        if (e) {
            if (e->refcount > 0) {
                *location = obj;
                weak_register_locked(location, obj);
            } else {
                *location = nil;
                obj = nil;
            }
        } else {
            *location = obj;
        }
    }
    pthread_mutex_unlock(&g_arc_lock);
    return obj;
}

id objc_loadWeakRetained(id *location) {
    if (!location) {
        return nil;
    }
    pthread_mutex_lock(&g_arc_lock);
    id obj = *location;
    if (obj) {
        RefEntry *e = ref_table_find(obj);
        if (e) {
            if (e->refcount > 0) {
                e->refcount++;
            } else {
                obj = nil;
            }
        }
    }
    pthread_mutex_unlock(&g_arc_lock);
    return obj;
}

id objc_loadWeak(id *location) {
    return objc_autorelease(objc_loadWeakRetained(location));
}

void objc_destroyWeak(id *location) {
    if (!location) {
        return;
    }
    pthread_mutex_lock(&g_arc_lock);
    weak_unregister_locked(location);
    *location = nil;
    pthread_mutex_unlock(&g_arc_lock);
}

void objc_copyWeak(id *dst, id *src) {
    id obj = objc_loadWeakRetained(src);
    objc_initWeak(dst, obj);
    objc_release(obj);
}

void objc_moveWeak(id *dst, id *src) {
    id obj = objc_loadWeakRetained(src);
    objc_destroyWeak(src);
    objc_initWeak(dst, obj);
    objc_release(obj);
}

/* --- Property accessors: what clang calls for a synthesized property which is atomic or copies --- */

static pthread_mutex_t g_prop_lock = PTHREAD_MUTEX_INITIALIZER;

id objc_getProperty(id self, SEL _cmd, ptrdiff_t offset, BOOL atomic) {
    (void)_cmd;
    if (!self) {
        return nil;
    }
    id *slot = (id *)((char *)self + offset);
    id val;
    if (atomic) {
        pthread_mutex_lock(&g_prop_lock);
        val = objc_retain(*slot);
        pthread_mutex_unlock(&g_prop_lock);
    } else {
        val = objc_retain(*slot);
    }
    return objc_autorelease(val);
}

/* shouldCopy: 0 retain, 1 copy, 2 mutableCopy (a negative value is the same as 1) */
void objc_setProperty(id self, SEL _cmd, ptrdiff_t offset, id newValue, BOOL atomic, signed char shouldCopy) {
    (void)_cmd;
    if (!self) {
        return;
    }
    id *slot = (id *)((char *)self + offset);
    id value = newValue;
    if (shouldCopy && newValue) {
        if (_objc_is_block(newValue)) {
            /* objc_retain copies a stack block to the heap and returns the copy */
            value = objc_retain(newValue);
        } else {
            static SEL copy_sel, mutable_copy_sel;
            if (!copy_sel) {
                copy_sel = sel_registerName("copy");
                mutable_copy_sel = sel_registerName("mutableCopy");
            }
            SEL sel = shouldCopy == 2 ? mutable_copy_sel : copy_sel;
            IMP imp = _objc_find_method_imp(newValue->isa, sel);
            value = imp ? imp(newValue, sel) : objc_retain(newValue);
        }
    } else {
        value = objc_retain(newValue);
    }
    id prev;
    if (atomic) {
        pthread_mutex_lock(&g_prop_lock);
        prev = *slot;
        *slot = value;
        pthread_mutex_unlock(&g_prop_lock);
    } else {
        prev = *slot;
        *slot = value;
    }
    objc_release(prev);
}

/* The variants which clang calls with the offset after the value (objc_setProperty_atomic and the others) */
void objc_setProperty_atomic(id self, SEL _cmd, id newValue, ptrdiff_t offset) {
    objc_setProperty(self, _cmd, offset, newValue, YES, 0);
}

void objc_setProperty_nonatomic(id self, SEL _cmd, id newValue, ptrdiff_t offset) {
    objc_setProperty(self, _cmd, offset, newValue, NO, 0);
}

void objc_setProperty_atomic_copy(id self, SEL _cmd, id newValue, ptrdiff_t offset) {
    objc_setProperty(self, _cmd, offset, newValue, YES, 1);
}

void objc_setProperty_nonatomic_copy(id self, SEL _cmd, id newValue, ptrdiff_t offset) {
    objc_setProperty(self, _cmd, offset, newValue, NO, 1);
}

void objc_copyStruct(void *dest, const void *src, ptrdiff_t size, BOOL atomic, BOOL hasStrong) {
    (void)hasStrong;
    if (!dest || !src || size <= 0) {
        return;
    }
    if (atomic) {
        pthread_mutex_lock(&g_prop_lock);
    }
    memcpy(dest, src, (size_t)size);
    if (atomic) {
        pthread_mutex_unlock(&g_prop_lock);
    }
}

void objc_getPropertyStruct(void *dest, const void *src, ptrdiff_t size, BOOL atomic, BOOL hasStrong) {
    objc_copyStruct(dest, src, size, atomic, hasStrong);
}

void objc_setPropertyStruct(void *dest, const void *src, ptrdiff_t size, BOOL atomic, BOOL hasStrong) {
    objc_copyStruct(dest, src, size, atomic, hasStrong);
}
