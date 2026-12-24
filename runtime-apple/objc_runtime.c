/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The classes, selectors and the message dispatch for clang -fobjc-runtime=macosx (Apple's non-fragile ABI): clang
 * emits the classes as static data, this file registers them (_objc_map_images, called for every image by
 * objc_image_init.c), looks methods up, calls +load and +initialize, and implements the public runtime API. The
 * reference counting is in objc_arc.c. See README.md.
 */

#include "objc_private.h"

#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

/* The cache pointer of every class which clang emits points here; the runtime does not use it */
struct {
    void *buckets;
    uint32_t mask;
    uint32_t occupied;
} _objc_empty_cache;

/* One lock for the class table, the method lists and the method cache inserts; the cache reads need none. It is
 * never held while the code of the program runs (+load, +initialize, methods). */
static pthread_mutex_t g_rt_lock = PTHREAD_MUTEX_INITIALIZER;

static inline class_rw_t *rw_of(Class cls) {
    return (cls->bits & RW_REALIZED_BIT) ? (class_rw_t *)(cls->bits & ~CLASS_BITS_MASK) : NULL;
}

static inline const class_ro_t *ro_of(Class cls) {
    class_rw_t *rw = rw_of(cls);
    return rw ? rw->ro : (const class_ro_t *)(cls->bits & ~CLASS_BITS_MASK);
}

static inline Class super_of(Class cls) {
    class_rw_t *rw = rw_of(cls);
    return (rw && rw->objc_super) ? rw->objc_super : cls->superclass;
}

static void *xcalloc(size_t n, size_t size) {
    void *p = calloc(n, size);
    if (!p) {
        abort();
    }
    return p;
}

/* --- Selectors: the address of the uniqued name --- */

static pthread_mutex_t g_sel_lock = PTHREAD_MUTEX_INITIALIZER;
static const char **g_sel_tab;
static size_t g_sel_cap;
static size_t g_sel_count;

static size_t hash_string(const char *s) {
    size_t h = 1469598103934665603ULL;
    for (; *s; s++) {
        h = (h ^ (unsigned char)*s) * 1099511628211ULL;
    }
    return h;
}

/* sel_tab is grown with the lock held */
static void sel_table_grow(void) {
    size_t cap = g_sel_cap ? g_sel_cap * 2 : 4096;
    const char **tab = xcalloc(cap, sizeof(char *));
    for (size_t i = 0; i < g_sel_cap; i++) {
        if (g_sel_tab[i]) {
            size_t idx = hash_string(g_sel_tab[i]) & (cap - 1);
            while (tab[idx]) {
                idx = (idx + 1) & (cap - 1);
            }
            tab[idx] = g_sel_tab[i];
        }
    }
    free(g_sel_tab);
    g_sel_tab = tab;
    g_sel_cap = cap;
}

/* The name of a selector which is in static memory (a name in an image) is not copied */
static SEL sel_intern(const char *name, int copy) {
    pthread_mutex_lock(&g_sel_lock);
    if ((g_sel_count + 1) * 2 > g_sel_cap) {
        sel_table_grow();
    }
    size_t mask = g_sel_cap - 1;
    size_t idx = hash_string(name) & mask;
    while (g_sel_tab[idx]) {
        if (g_sel_tab[idx] == name || strcmp(g_sel_tab[idx], name) == 0) {
            SEL found = (SEL)g_sel_tab[idx];
            pthread_mutex_unlock(&g_sel_lock);
            return found;
        }
        idx = (idx + 1) & mask;
    }
    const char *stored = name;
    if (copy) {
        stored = strdup(name);
        if (!stored) {
            abort();
        }
    }
    g_sel_tab[idx] = stored;
    g_sel_count++;
    pthread_mutex_unlock(&g_sel_lock);
    return (SEL)stored;
}

SEL sel_registerName(const char *name) {
    return name ? sel_intern(name, 1) : NULL;
}

const char *sel_getName(SEL sel) {
    return sel ? (const char *)sel : "";
}

/* (selectors are uniqued here: one name is one pointer) */
BOOL sel_isEqual(SEL lhs, SEL rhs) {
    return lhs == rhs;
}

/* --- The method cache: one global table, direct mapped, filled with g_rt_lock held, read without any lock --- */

#define CACHE_SIZE 8192

typedef struct {
    uint32_t seq; /* odd while the entry is being written */
    Class cls;
    SEL sel;
    IMP imp;
} cache_entry_t;

static cache_entry_t g_cache[CACHE_SIZE];

static inline cache_entry_t *cache_slot(Class cls, SEL sel) {
    uintptr_t x = (uintptr_t)cls * 0x9E3779B97F4A7C15ULL ^ (uintptr_t)sel * 0xC2B2AE3D27D4EB4FULL;
    return &g_cache[(x >> 40) & (CACHE_SIZE - 1)];
}

static inline IMP cache_get(Class cls, SEL sel) {
    cache_entry_t *e = cache_slot(cls, sel);
    uint32_t s1 = __atomic_load_n(&e->seq, __ATOMIC_ACQUIRE);
    if (s1 & 1) {
        return NULL;
    }
    Class ec = e->cls;
    SEL es = e->sel;
    IMP ei = e->imp;
    __atomic_thread_fence(__ATOMIC_ACQUIRE);
    uint32_t s2 = __atomic_load_n(&e->seq, __ATOMIC_RELAXED);
    if (s1 != s2 || ec != cls || es != sel) {
        return NULL;
    }
    return ei;
}

static void cache_write_locked(cache_entry_t *e, Class cls, SEL sel, IMP imp) {
    uint32_t s = e->seq;
    __atomic_store_n(&e->seq, s + 1, __ATOMIC_RELAXED);
    __atomic_thread_fence(__ATOMIC_RELEASE);
    e->cls = cls;
    e->sel = sel;
    e->imp = imp;
    __atomic_store_n(&e->seq, s + 2, __ATOMIC_RELEASE);
}

static void cache_flush_locked(void) {
    for (size_t i = 0; i < CACHE_SIZE; i++) {
        if (g_cache[i].cls) {
            cache_write_locked(&g_cache[i], NULL, NULL, NULL);
        }
    }
}

/* --- The class table (by name) --- */

static Class *g_class_tab;
static size_t g_class_cap;
static size_t g_class_count;

static void class_table_grow_locked(void) {
    size_t cap = g_class_cap ? g_class_cap * 2 : 1024;
    Class *tab = xcalloc(cap, sizeof(Class));
    for (size_t i = 0; i < g_class_cap; i++) {
        if (g_class_tab[i]) {
            size_t idx = hash_string(ro_of(g_class_tab[i])->name) & (cap - 1);
            while (tab[idx]) {
                idx = (idx + 1) & (cap - 1);
            }
            tab[idx] = g_class_tab[i];
        }
    }
    free(g_class_tab);
    g_class_tab = tab;
    g_class_cap = cap;
}

static Class class_table_find_locked(const char *name) {
    if (!g_class_cap) {
        return Nil;
    }
    size_t mask = g_class_cap - 1;
    size_t idx = hash_string(name) & mask;
    while (g_class_tab[idx]) {
        if (strcmp(ro_of(g_class_tab[idx])->name, name) == 0) {
            return g_class_tab[idx];
        }
        idx = (idx + 1) & mask;
    }
    return Nil;
}

/* the first class of a name wins */
static void class_table_add_locked(Class cls) {
    const char *name = ro_of(cls)->name;
    if (class_table_find_locked(name)) {
        return;
    }
    if ((g_class_count + 1) * 2 > g_class_cap) {
        class_table_grow_locked();
    }
    size_t mask = g_class_cap - 1;
    size_t idx = hash_string(name) & mask;
    while (g_class_tab[idx]) {
        idx = (idx + 1) & mask;
    }
    g_class_tab[idx] = cls;
    g_class_count++;
}

Class objc_lookUpClass(const char *name) {
    if (!name) {
        return Nil;
    }
    pthread_mutex_lock(&g_rt_lock);
    Class cls = class_table_find_locked(name);
    pthread_mutex_unlock(&g_rt_lock);
    return cls;
}

Class objc_getClass(const char *name) {
    return objc_lookUpClass(name);
}

/* --- Method and protocol lists of a class --- */

static void rw_add_methods_locked(class_rw_t *rw, method_list_t *ml) {
    if (!ml || ml->count == 0) {
        return;
    }
    for (uint32_t i = 0; i < rw->methodCount; i++) {
        if (rw->methods[i] == ml) {
            return;
        }
    }
    if (rw->methodCount == rw->methodCap) {
        rw->methodCap = rw->methodCap ? rw->methodCap * 2 : 4;
        rw->methods = realloc(rw->methods, rw->methodCap * sizeof(*rw->methods));
        if (!rw->methods) {
            abort();
        }
    }
    /* newest first */
    memmove(rw->methods + 1, rw->methods, rw->methodCount * sizeof(*rw->methods));
    rw->methods[0] = ml;
    rw->methodCount++;
}

static void rw_add_protocols_locked(class_rw_t *rw, protocol_list_t *pl) {
    if (!pl || pl->count == 0) {
        return;
    }
    for (uint32_t i = 0; i < rw->protocolCount; i++) {
        if (rw->protocols[i] == pl) {
            return;
        }
    }
    if (rw->protocolCount == rw->protocolCap) {
        rw->protocolCap = rw->protocolCap ? rw->protocolCap * 2 : 2;
        rw->protocols = realloc(rw->protocols, rw->protocolCap * sizeof(*rw->protocols));
        if (!rw->protocols) {
            abort();
        }
    }
    rw->protocols[rw->protocolCount++] = pl;
}

/* Replaces the method names (C strings) by the selectors */
static void fix_method_list(method_list_t *ml) {
    if (!ml || (ml->entsizeAndFlags & ML_UNIQUED)) {
        return;
    }
    if (ml->entsizeAndFlags & 0x80000000u) {
        fprintf(stderr, "[objc_runtime] relative method lists are not supported\n");
        abort();
    }
    size_t entsize = ml->entsizeAndFlags & ~3u;
    char *p = (char *)(ml + 1);
    for (uint32_t i = 0; i < ml->count; i++, p += entsize) {
        method_t *m = (method_t *)p;
        m->name = (const char *)sel_intern(m->name, 0);
    }
    ml->entsizeAndFlags |= ML_UNIQUED;
}

static inline method_t *method_at(method_list_t *ml, uint32_t i) {
    return (method_t *)((char *)(ml + 1) + i * (size_t)(ml->entsizeAndFlags & ~3u));
}

static method_t *find_method_in_class_locked(Class cls, SEL sel) {
    class_rw_t *rw = rw_of(cls);
    if (!rw) {
        return NULL;
    }
    for (uint32_t k = 0; k < rw->methodCount; k++) {
        method_list_t *ml = rw->methods[k];
        for (uint32_t i = 0; i < ml->count; i++) {
            method_t *m = method_at(ml, i);
            if ((SEL)m->name == sel) {
                return m;
            }
        }
    }
    return NULL;
}

static method_t *find_method_locked(Class cls, SEL sel) {
    for (Class c = cls; c; c = super_of(c)) {
        method_t *m = find_method_in_class_locked(c, sel);
        if (m) {
            return m;
        }
    }
    return NULL;
}

/* The IMP for sel in cls and its superclasses, or NULL. Does not call +initialize. */
static IMP find_imp_cached(Class cls, SEL sel) {
    if (!cls || !sel) {
        return NULL;
    }
    IMP imp = cache_get(cls, sel);
    if (imp) {
        return imp;
    }
    pthread_mutex_lock(&g_rt_lock);
    method_t *m = find_method_locked(cls, sel);
    imp = m ? m->imp : NULL;
    /* The class (for a metaclass: its class) has to be initialized before a message hits the cache: an uninitialized
     * class gets only the slow path, which calls +initialize. The flag is set on the metaclass, too. */
    class_rw_t *rw = rw_of(cls);
    if (imp && rw && (rw->flags & RW_INITIALIZED)) {
        cache_write_locked(cache_slot(cls, sel), cls, sel, imp);
    }
    pthread_mutex_unlock(&g_rt_lock);
    return imp;
}

IMP _objc_find_method_imp(Class cls, SEL sel) {
    return find_imp_cached(cls, sel);
}

/* The method of cls itself (not of a superclass) */
static IMP own_method_imp(Class cls, SEL sel) {
    pthread_mutex_lock(&g_rt_lock);
    method_t *m = find_method_in_class_locked(cls, sel);
    IMP imp = m ? m->imp : NULL;
    pthread_mutex_unlock(&g_rt_lock);
    return imp;
}

/* --- Realization: from the static class_ro_t to the class_rw_t --- */

/* The variable of an ivar offset is in read-only memory (clang puts it into .rodata on ELF): make its page writable */
static void make_writable(void *p, size_t size) {
    long pagesize = sysconf(_SC_PAGESIZE);
    uintptr_t start = (uintptr_t)p & ~(uintptr_t)(pagesize - 1);
    uintptr_t end = ((uintptr_t)p + size + (uintptr_t)pagesize - 1) & ~(uintptr_t)(pagesize - 1);
    if (mprotect((void *)start, end - start, PROT_READ | PROT_WRITE) != 0) {
        perror("[objc_runtime] mprotect of an ivar offset");
        abort();
    }
}

/* The non-fragile part of the ABI: the code of a subclass was compiled against the size of its superclass which the
 * @interface in the header shows; when the superclass has more ivars (declared in its @implementation, or added
 * later), the ivars of the subclass slide up: their offset variables and the instance size change. They move by a multiple
 * of the largest alignment among them: the first one may be a small one which does not begin at such an offset. */
static void reconcile_ivars(class_ro_t *ro, const class_ro_t *super_ro) {
    uint32_t newStart = super_ro->instanceSize;
    if (ro->instanceStart >= newStart) {
        return;
    }
    uint32_t alignment = 1;
    ivar_list_t *list = ro->ivars;
    size_t entsize = list ? (list->entsizeAndFlags & ~3u) : 0;
    for (uint32_t i = 0; list && i < list->count; i++) {
        ivar_t *iv = (ivar_t *)((char *)(list + 1) + i * entsize);
        if (iv->alignment_raw != (uint32_t)-1 && iv->alignment_raw < 6 && (1u << iv->alignment_raw) > alignment) {
            alignment = 1u << iv->alignment_raw;
        }
    }
    uint32_t delta = (newStart - ro->instanceStart + alignment - 1) & ~(alignment - 1);
    for (uint32_t i = 0; list && i < list->count; i++) {
        ivar_t *iv = (ivar_t *)((char *)(list + 1) + i * entsize);
        if (iv->offset) {
            make_writable(iv->offset, sizeof(*iv->offset));
            *iv->offset += (int32_t)delta;
        }
    }
    ro->instanceStart += delta;
    ro->instanceSize += delta;
}

/* A class which swiftc emitted has the Swift metadata in the layout of a runtime with Objective-C interop: after the
 * fields of struct objc_class come the flags, the instance sizes, the Description (+64) and so on. libswiftCore.so of the
 * Linux toolchain is built without interop and reads the same metadata with the fields of the Swift-only layout: the
 * flags at +16 and the Description at +40, where this layout has the cache pointer and the flags (+40, which no code
 * reads). The Swift runtime reads them for every class which becomes the argument of a generic type ([Greeter]), a
 * dynamic cast or a conformance check; without these two values it dereferences a null Description. The cache pointer
 * is not used by this runtime (see _objc_empty_cache).
 *
 * The Swift runtime also walks up the superclass chain (conformance lookups, dynamic casts). The Objective-C class
 * which the chain ends with (NSObject, or _TtCs12_SwiftObject for a class without an Objective-C ancestor) is a plain
 * struct objc_class, followed in memory by the next class: no Description. So the superclass field of the Swift
 * class gets a stand-in for the Objective-C class: a block of the size of the Swift metadata with a null superclass
 * and a Description which is a class descriptor without any content. The real superclass is kept in the rw part
 * (super_of), the Objective-C side never looks at the field. */
typedef struct {
    Class objc_class;
    char *stand_in;
} swift_stand_in_t;

static swift_stand_in_t *g_stand_ins;
static size_t g_stand_in_count;

static Class swift_stand_in_for_locked(Class objc_class) {
    for (size_t i = 0; i < g_stand_in_count; i++) {
        if (g_stand_ins[i].objc_class == objc_class) {
            return (Class)g_stand_ins[i].stand_in;
        }
    }
    char *metadata = xcalloc(1, 128);
    char *descriptor = xcalloc(1, 64);
    *(uint32_t *)descriptor = 16; /* ContextDescriptorKind::Class, not generic */
    /* the first word of the metadata of a class is a pointer (the kind is a value below 2048 otherwise) */
    memcpy(metadata, &objc_class, sizeof(objc_class));
    memcpy(metadata + 40, &descriptor, sizeof(descriptor));
    g_stand_ins = realloc(g_stand_ins, (g_stand_in_count + 1) * sizeof(*g_stand_ins));
    if (!g_stand_ins) {
        abort();
    }
    g_stand_ins[g_stand_in_count].objc_class = objc_class;
    g_stand_ins[g_stand_in_count].stand_in = metadata;
    g_stand_in_count++;
    return (Class)metadata;
}

static void swift_fix_class_metadata(Class cls, class_rw_t *rw) {
    char *p = (char *)cls;
    memset(p + 16, 0, 8);
    memcpy(p + 40, p + 64, sizeof(void *));
    if (cls->superclass && !(cls->superclass->bits & 3)) {
        rw->objc_super = cls->superclass;
        cls->superclass = swift_stand_in_for_locked(rw->objc_super);
    }
}

static void realize_locked(Class cls) {
    if (!cls || (cls->bits & RW_REALIZED_BIT)) {
        return;
    }
    const class_ro_t *ro = (const class_ro_t *)(cls->bits & ~CLASS_BITS_MASK);
    class_rw_t *rw = xcalloc(1, sizeof(*rw));
    rw->ro = ro;
    if (ro->flags & RO_META) {
        rw->flags |= RW_META;
    }
    /* set first: the class, its metaclass and the root metaclass refer to each other. Bits 0 and 1 (the Swift
     * flags of a class which swiftc emitted) are kept. */
    cls->bits = (uintptr_t)rw | RW_REALIZED_BIT | (cls->bits & 3);

    if (super_of(cls)) {
        realize_locked(super_of(cls));
    }
    if (cls->isa) {
        realize_locked(cls->isa);
    }
    fix_method_list(ro->baseMethods);
    rw_add_methods_locked(rw, ro->baseMethods);
    rw_add_protocols_locked(rw, ro->baseProtocols);

    if (!(ro->flags & RO_META)) {
        class_table_add_locked(cls);
        if (super_of(cls)) {
            reconcile_ivars((class_ro_t *)ro, ro_of(super_of(cls)));
        }
        if (cls->bits & 3) {
            swift_fix_class_metadata(cls, rw);
        }
    }
}

static void attach_category_locked(category_t *cat) {
    Class cls = cat->cls;
    if (!cls) {
        return;
    }
    realize_locked(cls);
    class_rw_t *rw = rw_of(cls);
    class_rw_t *mrw = cls->isa ? rw_of(cls->isa) : NULL;
    fix_method_list(cat->instanceMethods);
    fix_method_list(cat->classMethods);
    rw_add_methods_locked(rw, cat->instanceMethods);
    if (mrw) {
        rw_add_methods_locked(mrw, cat->classMethods);
    }
    rw_add_protocols_locked(rw, cat->protocols);
}

static SEL g_sel_load;
static SEL g_sel_initialize;

static void call_load(Class cls) {
    class_rw_t *rw = rw_of(cls);
    if (!rw || (rw->flags & RW_LOADED)) {
        return;
    }
    if (super_of(cls)) {
        call_load(super_of(cls));
    }
    rw->flags |= RW_LOADED;
    /* only the +load which the class itself defines: the base methods of its metaclass */
    class_rw_t *mrw = rw_of(cls->isa);
    method_list_t *ml = mrw ? mrw->ro->baseMethods : NULL;
    if (!ml) {
        return;
    }
    for (uint32_t i = 0; i < ml->count; i++) {
        method_t *m = method_at(ml, i);
        if ((SEL)m->name == g_sel_load) {
            ((void (*)(id, SEL))(void *)m->imp)((id)cls, g_sel_load);
            return;
        }
    }
}

static void call_category_load(category_t *cat) {
    method_list_t *ml = cat->classMethods;
    if (!ml || !cat->cls) {
        return;
    }
    for (uint32_t i = 0; i < ml->count; i++) {
        method_t *m = method_at(ml, i);
        if ((SEL)m->name == g_sel_load) {
            ((void (*)(id, SEL))(void *)m->imp)((id)cat->cls, g_sel_load);
            return;
        }
    }
}

void _objc_map_images(const struct objc_image_ranges *r) {
    g_sel_load = sel_intern("load", 0);
    g_sel_initialize = sel_intern("initialize", 0);

    for (SEL *p = r->selrefs_start; p < r->selrefs_stop; p++) {
        if (*p) {
            *p = sel_intern((const char *)*p, 0);
        }
    }

    pthread_mutex_lock(&g_rt_lock);
    for (Class *p = r->classlist_start; p < r->classlist_stop; p++) {
        realize_locked(*p);
    }
    for (category_t **p = r->catlist_start; p < r->catlist_stop; p++) {
        attach_category_locked(*p);
    }
    cache_flush_locked();
    pthread_mutex_unlock(&g_rt_lock);

    for (Class *p = r->nlclslist_start; p < r->nlclslist_stop; p++) {
        if (*p) {
            call_load(*p);
        }
    }
    for (category_t **p = r->nlcatlist_start; p < r->nlcatlist_stop; p++) {
        call_category_load(*p);
    }
}

/* --- +initialize --- */

/* The classes whose +initialize is running, and on which thread. The entries are on the stacks of those threads. */
struct initializing_class {
    Class cls;
    pthread_t thread;
    struct initializing_class *next;
};

static pthread_mutex_t g_initialize_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_initialize_done = PTHREAD_COND_INITIALIZER;
static struct initializing_class *g_initializing = NULL;

/* Runs +initialize, of the superclasses first, or waits for the thread which is running it (a message to a class
 * which is not initialized yet must not go on before +initialize is done). A message which the +initialize of a class
 * sends to that class goes on, on its own thread. */
static void ensure_initialized(Class cls) {
    class_rw_t *rw = rw_of(cls);
    if (!rw || (__atomic_load_n(&rw->flags, __ATOMIC_ACQUIRE) & (RW_META | RW_INITIALIZED))) {
        return;
    }
    if (super_of(cls)) {
        ensure_initialized(super_of(cls));
    }
    pthread_mutex_lock(&g_initialize_lock);
    for (;;) {
        if (__atomic_load_n(&rw->flags, __ATOMIC_ACQUIRE) & RW_INITIALIZED) {
            pthread_mutex_unlock(&g_initialize_lock);
            return;
        }
        struct initializing_class *running = g_initializing;
        while (running && running->cls != cls) {
            running = running->next;
        }
        if (!running) {
            break;
        }
        if (pthread_equal(running->thread, pthread_self())) {
            pthread_mutex_unlock(&g_initialize_lock);
            return;
        }
        pthread_cond_wait(&g_initialize_done, &g_initialize_lock);
    }
    struct initializing_class entry = { cls, pthread_self(), g_initializing };
    g_initializing = &entry;
    pthread_mutex_unlock(&g_initialize_lock);

    if (!g_sel_initialize) {
        g_sel_initialize = sel_intern("initialize", 0);
    }
    /* the +initialize which the class itself defines, not an inherited one */
    IMP imp = own_method_imp(cls->isa, g_sel_initialize);
    if (imp) {
        ((void (*)(id, SEL))(void *)imp)((id)cls, g_sel_initialize);
    }

    pthread_mutex_lock(&g_initialize_lock);
    struct initializing_class **link = &g_initializing;
    while (*link != &entry) {
        link = &(*link)->next;
    }
    *link = entry.next;
    __atomic_fetch_or(&rw->flags, RW_INITIALIZED, __ATOMIC_RELEASE);
    class_rw_t *mrw = cls->isa ? rw_of(cls->isa) : NULL;
    if (mrw) {
        __atomic_fetch_or(&mrw->flags, RW_INITIALIZED, __ATOMIC_RELEASE);
    }
    pthread_cond_broadcast(&g_initialize_done);
    pthread_mutex_unlock(&g_initialize_lock);
}

/* --- Dispatch --- */

static id unimplemented_method(id self, SEL _cmd, ...) {
    Class cls = self ? self->isa : Nil;
    fprintf(stderr, "[objc_runtime] unrecognized selector '%s' sent to class '%s'\n",
            _cmd ? sel_getName(_cmd) : "(null)", cls ? class_getName(cls) : "(null)");
    abort();
}

#ifdef __x86_64__
/* A method returning a struct in memory gets the result address before self and _cmd (aarch64 passes it in x8,
 * outside of the argument registers). */
static void unimplemented_method_stret(void *result, id self, SEL _cmd) {
    (void)result;
    unimplemented_method(self, _cmd);
}
#endif

static IMP lookup_slow(id self, Class cls, SEL sel) {
    if (_objc_is_block(self)) {
        static SEL copy_sel, copy_with_zone_sel;
        if (!copy_with_zone_sel) {
            copy_sel = sel_intern("copy", 0);
            copy_with_zone_sel = sel_intern("copyWithZone:", 0);
        }
        return sel == copy_sel || sel == copy_with_zone_sel ? (IMP)(void *)_objc_block_copy_imp : (IMP)(void *)unimplemented_method;
    }
    class_rw_t *rw = rw_of(cls);
    if (!rw) {
        return (IMP)(void *)unimplemented_method;
    }
    /* a message to a class is a message to its metaclass: it is the class which has to be initialized */
    ensure_initialized((rw->flags & RW_META) ? (Class)self : cls);
    IMP imp = find_imp_cached(cls, sel);
    return imp ? imp : (IMP)(void *)unimplemented_method;
}

/* Used by objc_msgSend: self is not nil. */
IMP objc_runtime_lookup(id self, SEL sel) {
    Class cls = self->isa;
    IMP imp = cache_get(cls, sel);
    if (imp) {
        return imp;
    }
    return lookup_slow(self, cls, sel);
}

static IMP lookup_from_class(Class cls, SEL sel) {
    IMP imp = find_imp_cached(cls, sel);
    return imp ? imp : (IMP)(void *)unimplemented_method;
}

/* Used by objc_msgSendSuper: the IMP for sel in super->super_class. */
IMP objc_runtime_lookup_super(struct objc_super *super, SEL sel) {
    return lookup_from_class(super->super_class, sel);
}

/* Used by objc_msgSendSuper2: the lookup starts at the superclass of the class where the calling method is defined */
IMP objc_runtime_lookup_super2(struct objc_super2 *super, SEL sel) {
    return lookup_from_class(super_of(super->current_class), sel);
}

#ifdef __x86_64__
/* Used by objc_msgSend_stret and objc_msgSendSuper_stret. */
IMP objc_runtime_lookup_stret(id self, SEL sel) {
    IMP imp = objc_runtime_lookup(self, sel);
    return imp == (IMP)(void *)unimplemented_method ? (IMP)(void *)unimplemented_method_stret : imp;
}

IMP objc_runtime_lookup_super_stret(struct objc_super *super, SEL sel) {
    IMP imp = objc_runtime_lookup_super(super, sel);
    return imp == (IMP)(void *)unimplemented_method ? (IMP)(void *)unimplemented_method_stret : imp;
}

IMP objc_runtime_lookup_super2_stret(struct objc_super2 *super, SEL sel) {
    IMP imp = objc_runtime_lookup_super2(super, sel);
    return imp == (IMP)(void *)unimplemented_method ? (IMP)(void *)unimplemented_method_stret : imp;
}
#endif

/* --- The public API --- */

Class object_getClass(id obj) {
    return obj ? obj->isa : Nil;
}

Class object_setClass(id obj, Class cls) {
    if (!obj || !cls) {
        return Nil;
    }
    Class prev = obj->isa;
    obj->isa = cls;
    return prev;
}

Class class_getSuperclass(Class cls) {
    return cls ? super_of(cls) : Nil;
}

Class _objc_super_of(Class cls) {
    return super_of(cls);
}

const char *class_getName(Class cls) {
    return cls ? ro_of(cls)->name : "";
}

Class *objc_copyClassList(unsigned int *outCount) {
    unsigned int count = 0;
    pthread_mutex_lock(&g_rt_lock);
    Class *list = g_class_count ? xcalloc(g_class_count, sizeof(Class)) : NULL;
    for (size_t i = 0; i < g_class_cap; i++) {
        if (g_class_tab[i]) {
            list[count++] = g_class_tab[i];
        }
    }
    pthread_mutex_unlock(&g_rt_lock);
    if (outCount) {
        *outCount = count;
    }
    return list;
}

size_t class_getInstanceSize(Class cls) {
    return cls ? (ro_of(cls)->instanceSize + sizeof(void *) - 1) & ~(sizeof(void *) - 1) : 0;
}

/* An Ivar is the ivar_t which clang emitted */
Ivar *class_copyIvarList(Class cls, unsigned int *outCount) {
    ivar_list_t *list = cls ? ro_of(cls)->ivars : NULL;
    unsigned int count = list ? list->count : 0;
    Ivar *ivars = count ? xcalloc(count, sizeof(Ivar)) : NULL;
    for (unsigned int i = 0; i < count; i++) {
        ivars[i] = (Ivar)(void *)((char *)(list + 1) + i * (list->entsizeAndFlags & ~3u));
    }
    if (outCount) {
        *outCount = count;
    }
    return ivars;
}

const char *ivar_getName(Ivar ivar) {
    return ivar ? ((ivar_t *)(void *)ivar)->name : NULL;
}

const char *ivar_getTypeEncoding(Ivar ivar) {
    return ivar ? ((ivar_t *)(void *)ivar)->type : NULL;
}

/* (a bit-field without a name has no offset variable) */
ptrdiff_t ivar_getOffset(Ivar ivar) {
    int32_t *offset = ivar ? ((ivar_t *)(void *)ivar)->offset : NULL;
    return offset ? *offset : 0;
}

IMP class_getMethodImplementation(Class cls, SEL sel) {
    return find_imp_cached(cls, sel);
}

BOOL class_respondsToSelector(Class cls, SEL sel) {
    return find_imp_cached(cls, sel) != NULL;
}

const char *class_getMethodTypeEncoding(Class cls, SEL sel) {
    if (!cls || !sel) {
        return NULL;
    }
    pthread_mutex_lock(&g_rt_lock);
    method_t *m = find_method_locked(cls, sel);
    const char *types = m ? m->types : NULL;
    pthread_mutex_unlock(&g_rt_lock);
    return types;
}

BOOL class_addMethod(Class cls, SEL name, IMP imp, const char *types) {
    if (!cls || !name || !imp) {
        return NO;
    }
    pthread_mutex_lock(&g_rt_lock);
    class_rw_t *rw = rw_of(cls);
    if (!rw || find_method_in_class_locked(cls, name)) {
        pthread_mutex_unlock(&g_rt_lock);
        return NO;
    }
    method_list_t *ml = xcalloc(1, sizeof(method_list_t) + sizeof(method_t));
    ml->entsizeAndFlags = sizeof(method_t) | ML_UNIQUED;
    ml->count = 1;
    method_t *m = method_at(ml, 0);
    m->name = (const char *)name;
    m->types = types ? strdup(types) : "";
    m->imp = imp;
    rw_add_methods_locked(rw, ml);
    cache_flush_locked();
    pthread_mutex_unlock(&g_rt_lock);
    return YES;
}

Class objc_allocateClassPair(Class superclass, const char *name, size_t extraBytes) {
    if (!name) {
        return Nil;
    }
    pthread_mutex_lock(&g_rt_lock);
    if (class_table_find_locked(name)) {
        pthread_mutex_unlock(&g_rt_lock);
        return Nil;
    }
    Class cls = xcalloc(1, sizeof(struct objc_class));
    Class meta = xcalloc(1, sizeof(struct objc_class));
    class_ro_t *ro = xcalloc(1, sizeof(*ro));
    class_ro_t *mro = xcalloc(1, sizeof(*mro));
    class_rw_t *rw = xcalloc(1, sizeof(*rw));
    class_rw_t *mrw = xcalloc(1, sizeof(*mrw));
    char *dupName = strdup(name);
    if (!dupName) {
        abort();
    }

    uint32_t superSize = superclass ? ro_of(superclass)->instanceSize : (uint32_t)sizeof(void *);
    ro->flags = superclass ? 0 : RO_ROOT;
    ro->instanceStart = superSize;
    ro->instanceSize = superSize + (uint32_t)extraBytes;
    ro->name = dupName;
    mro->flags = RO_META | (superclass ? 0 : RO_ROOT);
    mro->instanceStart = mro->instanceSize = (uint32_t)sizeof(struct objc_class);
    mro->name = dupName;
    rw->ro = ro;
    rw->flags = RW_DYNAMIC | RW_INITIALIZED | RW_CONSTRUCTING;
    mrw->ro = mro;
    mrw->flags = RW_DYNAMIC | RW_META | RW_INITIALIZED;

    Class root = superclass;
    while (root && super_of(root)) {
        root = super_of(root);
    }
    cls->isa = meta;
    cls->superclass = superclass;
    cls->cache = &_objc_empty_cache;
    cls->bits = (uintptr_t)rw | RW_REALIZED_BIT;
    meta->isa = root ? root->isa : meta;
    meta->superclass = superclass ? superclass->isa : cls;
    meta->cache = &_objc_empty_cache;
    meta->bits = (uintptr_t)mrw | RW_REALIZED_BIT;
    pthread_mutex_unlock(&g_rt_lock);
    return cls;
}

void objc_registerClassPair(Class cls) {
    if (!cls) {
        return;
    }
    pthread_mutex_lock(&g_rt_lock);
    class_rw_t *rw = rw_of(cls);
    if (rw) {
        rw->flags &= ~RW_CONSTRUCTING;
        class_table_add_locked(cls);
    }
    pthread_mutex_unlock(&g_rt_lock);
}

id class_createInstance(Class cls, size_t extraBytes) {
    if (!cls) {
        return nil;
    }
    size_t size = ro_of(cls)->instanceSize + extraBytes;
    if (size < sizeof(struct objc_object)) {
        size = sizeof(struct objc_object);
    }
    id obj = xcalloc(1, size);
    obj->isa = cls;
    _objc_arc_track(obj);
    return obj;
}

/* Every class from the object's class up to the root has a .cxx_destruct which releases the ivars of that class */
void _objc_run_cxx_destruct(id obj) {
    static SEL sel;
    if (!sel) {
        sel = sel_intern(".cxx_destruct", 0);
    }
    for (Class c = obj->isa; c; c = super_of(c)) {
        IMP dtor = own_method_imp(c, sel);
        if (dtor) {
            ((void (*)(id, SEL))(void *)dtor)(obj, sel);
        }
    }
}

id object_dispose(id obj) {
    if (!obj) {
        return nil;
    }
    _objc_run_cxx_destruct(obj);
    _objc_arc_untrack(obj);
    free(obj);
    return nil;
}

/* --- Protocols --- */

const char *protocol_getName(Protocol *protocol) {
    protocol_t *p = (protocol_t *)protocol;
    return (p && p->name) ? p->name : "";
}

/* Protocols are compared by name: every image has its own copy of a protocol */
static BOOL protocol_conforms_to(protocol_t *p, const char *name) {
    if (!p) {
        return NO;
    }
    if (p->name && strcmp(p->name, name) == 0) {
        return YES;
    }
    if (p->protocols) {
        for (uintptr_t i = 0; i < p->protocols->count; i++) {
            if (protocol_conforms_to(p->protocols->list[i], name)) {
                return YES;
            }
        }
    }
    return NO;
}

BOOL class_conformsToProtocol(Class cls, Protocol *protocol) {
    protocol_t *target = (protocol_t *)protocol;
    if (!cls || !target || !target->name) {
        return NO;
    }
    BOOL result = NO;
    pthread_mutex_lock(&g_rt_lock);
    for (Class c = cls; c && !result; c = super_of(c)) {
        class_rw_t *rw = rw_of(c);
        for (uint32_t k = 0; rw && k < rw->protocolCount && !result; k++) {
            protocol_list_t *pl = rw->protocols[k];
            for (uintptr_t i = 0; i < pl->count; i++) {
                if (protocol_conforms_to(pl->list[i], target->name)) {
                    result = YES;
                    break;
                }
            }
        }
    }
    pthread_mutex_unlock(&g_rt_lock);
    return result;
}

/* --- Entry points which the compiler and the Foundation of Apple's runtime call --- */

id objc_alloc(Class cls) {
    static SEL sel;
    if (!sel) {
        sel = sel_registerName("alloc");
    }
    return ((id (*)(id, SEL))objc_msgSend)((id)cls, sel);
}

id objc_allocWithZone(Class cls) {
    static SEL sel;
    if (!sel) {
        sel = sel_registerName("allocWithZone:");
    }
    /* ApeKitten has no zones: +allocWithZone: is +alloc unless a class implements it (Swift calls this for every
     * `NSString(...)`, whatever the class) */
    if (cls && find_imp_cached(cls->isa, sel)) {
        return ((id (*)(id, SEL, void *))objc_msgSend)((id)cls, sel, NULL);
    }
    return objc_alloc(cls);
}

id objc_alloc_init(Class cls) {
    static SEL sel;
    if (!sel) {
        sel = sel_registerName("init");
    }
    return ((id (*)(id, SEL))objc_msgSend)(objc_alloc(cls), sel);
}

id objc_opt_new(id cls) {
    static SEL sel;
    if (!sel) {
        sel = sel_registerName("new");
    }
    return ((id (*)(id, SEL))objc_msgSend)(cls, sel);
}

id objc_opt_self(id obj) {
    static SEL sel;
    if (!sel) {
        sel = sel_registerName("self");
    }
    return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
}

Class objc_opt_class(id obj) {
    static SEL sel;
    if (!sel) {
        sel = sel_registerName("class");
    }
    return ((Class (*)(id, SEL))objc_msgSend)(obj, sel);
}

BOOL objc_opt_isKindOfClass(id obj, Class cls) {
    static SEL sel;
    if (!sel) {
        sel = sel_registerName("isKindOfClass:");
    }
    return ((BOOL (*)(id, SEL, Class))(void *)objc_msgSend)(obj, sel, cls);
}

BOOL objc_opt_respondsToSelector(id obj, SEL aSelector) {
    static SEL sel;
    if (!sel) {
        sel = sel_registerName("respondsToSelector:");
    }
    return ((BOOL (*)(id, SEL, SEL))(void *)objc_msgSend)(obj, sel, aSelector);
}

void objc_enumerationMutation(id obj) {
    fprintf(stderr, "[objc_runtime] collection <%s: %p> was mutated while being enumerated\n",
            obj ? class_getName(obj->isa) : "(null)", (void *)obj);
    abort();
}

/* --- Exception personality stub (for ARC cleanup unwind tables) --- */

int __objc_personality_v0(int version, int actions, uint64_t exceptionClass, void *exceptionObject,
                          void *context) {
    (void)version;
    (void)actions;
    (void)exceptionClass;
    (void)exceptionObject;
    (void)context;
    return 8; /* _URC_CONTINUE_UNWIND */
}

/* clang calls it for this ABI where an exception leaves the cleanup which another one started, for example while a C
   array of objects is released. Without exceptions nothing gets there, but the code needs the symbol to link */
void objc_terminate(void) {
    fprintf(stderr, "[objc_runtime] an exception was thrown while another one was unwinding\n");
    abort();
}
