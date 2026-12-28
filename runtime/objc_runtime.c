/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#include <objc/runtime.h>
#include <pthread.h>
#include <sched.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/*
 * Minimal Objective-C 2.0 runtime for Clang -fobjc-runtime=gnustep-2.0 -fobjc-arc.
 * - Class & non-fragile ivar resolution via __objc_load
 * - Dynamic message dispatch (objc_msgSend + objc_msg_lookup_super)
 * - Small-object (tagged pointer) class registration
 * - ARC: reference counting, .cxx_destruct, dealloc, thread-local @autoreleasepool,
 *   and zeroing __weak references.
 */

struct objc_selector {
    const char *name;
    const char *types;
};

struct objc_object {
    Class isa;
};

struct objc_method {
    IMP imp;
    SEL sel;
    const char *types;
};

struct objc_method_list {
    struct objc_method_list *next;
    int32_t count;
    int64_t size;
    struct objc_method methods[];
};

struct objc_ivar {
    const char *name;
    const char *type;
    int32_t *offset;
    int32_t size;
    int32_t flags;
};

struct objc_ivar_list {
    int32_t count;
    int64_t size;
    struct objc_ivar ivars[];
};

#define OBJC_CLASS_INFO_META        (1ULL << 0)
#define OBJC_CLASS_INFO_RESOLVED    (1ULL << 4)
#define OBJC_CLASS_INFO_INITIALIZED (1ULL << 5)
#define OBJC_CLASS_INFO_LOADED      (1ULL << 6)

struct objc_protocol;

struct objc_protocol_list {
    struct objc_protocol_list *next;
    int64_t count;
    struct objc_protocol *list[];
};

struct objc_protocol {
    void *isa;
    const char *name;
    struct objc_protocol_list *protocols;
};

struct objc_category {
    const char *category_name;
    const char *class_name;
    struct objc_method_list *instance_methods;
    struct objc_method_list *class_methods;
    struct objc_protocol_list *protocols;
    void *instance_properties;
    void *class_properties;
};

struct objc_class {
    struct objc_class *isa;
    struct objc_class *super_class;
    const char *name;
    /* `long` as the compiler emits them: 64 bit, but 32 bit on Windows */
    long version;
    unsigned long info;
    long instance_size;
    struct objc_ivar_list *ivars;
    struct objc_method_list *methods;
    void *dtable;
    struct objc_class *subclass_list;
    struct objc_class *sibling_class;
    void *protocols_legacy;
    void *gc_object_type;
    struct objc_protocol_list *protocols;
    void *ivar_offsets;
    long extra_data;
    void *properties;
};

struct objc_init_struct {
    uint64_t version;
    void *selectors_start;
    void *selectors_stop;
    struct objc_class **classes_start;
    struct objc_class **classes_stop;
    void *class_refs_start;
    void *class_refs_stop;
    void *cats_start;
    void *cats_stop;
    void *protocols_start;
    void *protocols_stop;
    void *protocol_refs_start;
    void *protocol_refs_stop;
    void *class_aliases_start;
    void *class_aliases_stop;
    void *constant_strings_start;
    void *constant_strings_stop;
};

/* --- Concurrency --- */

/*
 * Classes, categories and methods can be added while other threads send messages. Sending a message takes no lock:
 *
 * - Whoever changes the class registry, the method or protocol lists, the pending categories or resolves a class
 *   holds g_runtime_lock. No code of a program or of another library (+load, +initialize) runs under it.
 * - Readers take no lock. What they can see is only ever added to: it is completed first and then published with a
 *   release store, which they read with an acquire load. A published list node or registry entry is never changed or
 *   freed.
 * - +initialize has a lock and a condition of its own, used only until the class is initialized.
 *
 * The reference counts and weak references have g_arc_lock, the selectors made at run time g_sel_lock, @synchronized
 * g_sync_lock, and atomic properties spin locks by the address of the property (g_prop_spin).
 */
static pthread_mutex_t g_runtime_lock = PTHREAD_MUTEX_INITIALIZER;

static inline unsigned long class_info(Class cls) {
    return __atomic_load_n(&cls->info, __ATOMIC_ACQUIRE);
}

/* Returns what the flags were before */
static inline unsigned long class_set_info(Class cls, unsigned long flag) {
    return __atomic_fetch_or(&cls->info, flag, __ATOMIC_ACQ_REL);
}

static inline struct objc_method_list *class_method_lists(Class cls) {
    return __atomic_load_n(&cls->methods, __ATOMIC_ACQUIRE);
}

static inline struct objc_protocol_list *class_protocol_lists(Class cls) {
    return __atomic_load_n(&cls->protocols, __ATOMIC_ACQUIRE);
}

/* Raised after every change of a method list, which makes what the method caches hold outdated */
static unsigned long g_method_generation = 1;

static inline void publish_method_list(struct objc_class *cls, struct objc_method_list *ml) {
    ml->next = cls->methods;
    __atomic_store_n(&cls->methods, ml, __ATOMIC_RELEASE);
    __atomic_fetch_add(&g_method_generation, 1, __ATOMIC_RELEASE);
}

/* --- Class registry, categories, and resolution --- */

/* Readers have no lock: an array which has become too small is replaced and never freed (all of the old ones together
 * are smaller than the current one). The count is published after the entry and the array it is in. */
static struct objc_class **g_registered_classes = NULL;
static size_t g_registered_class_count = 0;
static size_t g_registered_class_cap = 0;

static struct objc_category **g_pending_cats = NULL;
static size_t g_pending_cat_count = 0;
static size_t g_pending_cat_cap = 0;

static void register_class_locked(struct objc_class *cls) {
    if (!cls || !cls->name) {
        return;
    }
    for (size_t i = 0; i < g_registered_class_count; i++) {
        if (g_registered_classes[i] == cls) {
            return;
        }
    }
    if (g_registered_class_count == g_registered_class_cap) {
        size_t new_cap = g_registered_class_cap ? g_registered_class_cap * 2 : 64;
        struct objc_class **next = (struct objc_class **)malloc(new_cap * sizeof(struct objc_class *));
        if (!next) {
            abort();
        }
        if (g_registered_class_count) {
            memcpy(next, g_registered_classes, g_registered_class_count * sizeof(struct objc_class *));
        }
        __atomic_store_n(&g_registered_classes, next, __ATOMIC_RELEASE);
        g_registered_class_cap = new_cap;
    }
    g_registered_classes[g_registered_class_count] = cls;
    __atomic_store_n(&g_registered_class_count, g_registered_class_count + 1, __ATOMIC_RELEASE);
}

Class objc_getClass(const char *name) {
    if (!name) {
        return Nil;
    }
    /* the count first: the array read afterwards holds at least that many */
    size_t count = __atomic_load_n(&g_registered_class_count, __ATOMIC_ACQUIRE);
    struct objc_class **classes = __atomic_load_n(&g_registered_classes, __ATOMIC_ACQUIRE);
    for (size_t i = 0; i < count; i++) {
        if (classes[i]->name && strcmp(classes[i]->name, name) == 0) {
            return classes[i];
        }
    }
    return Nil;
}

Class class_getSuperclass(Class cls) {
    return cls ? cls->super_class : Nil;
}

static void attach_method_list(struct objc_class *cls, struct objc_method_list *ml) {
    if (!cls || !ml || ml->count == 0) {
        return;
    }
    /* Avoid double-attaching the same list */
    for (struct objc_method_list *cur = cls->methods; cur != NULL; cur = cur->next) {
        if (cur == ml) {
            return;
        }
    }
    publish_method_list(cls, ml);
}

static void attach_protocol_list(struct objc_class *cls, struct objc_protocol_list *pl) {
    if (!cls || !pl || pl->count == 0) {
        return;
    }
    for (struct objc_protocol_list *cur = cls->protocols; cur != NULL; cur = cur->next) {
        if (cur == pl) {
            return;
        }
    }
    pl->next = cls->protocols;
    __atomic_store_n(&cls->protocols, pl, __ATOMIC_RELEASE);
}

static BOOL try_attach_category(struct objc_category *cat) {
    if (!cat || !cat->class_name) {
        return YES;
    }
    Class cls = objc_getClass(cat->class_name);
    if (!cls) {
        return NO;
    }
    attach_method_list(cls, cat->instance_methods);
    if (cls->isa) {
        attach_method_list(cls->isa, cat->class_methods);
    }
    attach_protocol_list(cls, cat->protocols);
    return YES;
}

static void enqueue_pending_category(struct objc_category *cat) {
    for (size_t i = 0; i < g_pending_cat_count; i++) {
        if (g_pending_cats[i] == cat) {
            return;
        }
    }
    if (g_pending_cat_count == g_pending_cat_cap) {
        size_t new_cap = g_pending_cat_cap ? g_pending_cat_cap * 2 : 32;
        struct objc_category **next = (struct objc_category **)realloc(
            g_pending_cats, new_cap * sizeof(struct objc_category *));
        if (!next) {
            abort();
        }
        g_pending_cats = next;
        g_pending_cat_cap = new_cap;
    }
    g_pending_cats[g_pending_cat_count++] = cat;
}

static void drain_pending_categories(void) {
    size_t out = 0;
    for (size_t i = 0; i < g_pending_cat_count; i++) {
        if (!try_attach_category(g_pending_cats[i])) {
            g_pending_cats[out++] = g_pending_cats[i];
        }
    }
    g_pending_cat_count = out;
}

static IMP lookup_method_own_class(Class cls, const char *target);

/* Bits 3 to 8 of the flags of an ivar hold log2 of its alignment */
static inline int64_t ivar_alignment(const struct objc_ivar *ivar) {
    unsigned shift = ((uint32_t)ivar->flags >> 3) & 63;
    return shift < 16 ? (int64_t)1 << shift : 1;
}

/*
 * What the offsets of the ivars of a class count from, for a superclass of super_size bytes.
 *
 * The compiler wrote every offset as the distance from the end of the superclass as the @interface shows it, whose size
 * is rounded up to its alignment. It puts the first small ivars into the padding at that end, so their distances are
 * negative. When the superclass has more ivars than the @interface shows (declared in its @implementation, or added
 * later), there is no padding at its real end: adding its size alone puts these ivars on top of the hidden ones. So all
 * ivars of the class move up together, until the lowest is behind the superclass and every one is aligned. They keep
 * the distances between them which the compiler chose (bit-fields share bytes).
 */
static int64_t ivars_base(const struct objc_ivar_list *ivars, int64_t super_size) {
    int64_t lowest = 0, alignment = 1;
    for (int32_t i = 0; ivars && i < ivars->count; i++) {
        const struct objc_ivar *ivar = &ivars->ivars[i];
        if (ivar->offset) {
            lowest = *ivar->offset < lowest ? *ivar->offset : lowest;
            alignment = ivar_alignment(ivar) > alignment ? ivar_alignment(ivar) : alignment;
        }
    }
    int64_t start = super_size - lowest;
    for (int64_t base = start; base < start + alignment; base++) {
        BOOL aligned = YES;
        for (int32_t i = 0; ivars && aligned && i < ivars->count; i++) {
            const struct objc_ivar *ivar = &ivars->ivars[i];
            aligned = !ivar->offset || (base + *ivar->offset) % ivar_alignment(ivar) == 0;
        }
        if (aligned) {
            return base;
        }
    }
    /* ivars which the program itself keeps unaligned (packed): the distances count from a multiple of a pointer's size */
    return (start + (int64_t)sizeof(void *) - 1) & ~((int64_t)sizeof(void *) - 1);
}

static void resolve_class_locked(struct objc_class *cls) {
    if (!cls || (class_info(cls) & OBJC_CLASS_INFO_RESOLVED)) {
        return;
    }

    int64_t super_size = 0;
    if (cls->super_class) {
        resolve_class_locked(cls->super_class);
        super_size = cls->super_class->instance_size;
    }

    int64_t own_size = cls->instance_size < 0 ? -cls->instance_size : cls->instance_size;
    int64_t base = 0;
    if (super_size > 0) {
        base = ivars_base(cls->ivars, super_size);
        for (int32_t i = 0; cls->ivars && i < cls->ivars->count; i++) {
            if (cls->ivars->ivars[i].offset) {
                *(cls->ivars->ivars[i].offset) += (int32_t)base;
            }
        }
    }
    const int64_t pointer_size = (int64_t)sizeof(void *);
    cls->instance_size = (long)((base + own_size + pointer_size - 1) & ~(pointer_size - 1));

    /* Wire up metaclass superclass chain */
    if (cls->isa) {
        if (cls->super_class) {
            cls->isa->super_class = cls->super_class->isa;
        } else {
            /* Root metaclass inherits from root class */
            cls->isa->super_class = cls;
        }
    }

    class_set_info(cls, OBJC_CLASS_INFO_RESOLVED);
    register_class_locked(cls);
}

static void resolve_class(struct objc_class *cls) {
    if (!cls || (class_info(cls) & OBJC_CLASS_INFO_RESOLVED)) {
        return;
    }
    pthread_mutex_lock(&g_runtime_lock);
    resolve_class_locked(cls);
    pthread_mutex_unlock(&g_runtime_lock);
}

#ifdef _WIN32
/* objc_pin_win32.c */
extern void _cr_objc_pin_module(const void *address);
#endif

void __objc_load(struct objc_init_struct *init) {
    if (!init) {
        return;
    }
#ifdef _WIN32
    /* init is in the data of the module which registers: FreeLibrary must not unmap what is about to be kept */
    _cr_objc_pin_module(init);
#endif
    pthread_mutex_lock(&g_runtime_lock);
    for (struct objc_class **p = init->classes_start; p < init->classes_stop; p++) {
        if (*p) {
            resolve_class_locked(*p);
        }
    }
    if (init->cats_start && init->cats_stop) {
        struct objc_category *start = (struct objc_category *)init->cats_start;
        struct objc_category *stop = (struct objc_category *)init->cats_stop;
        for (struct objc_category *cat = start; cat < stop; cat++) {
            if (cat->class_name) {
                if (!try_attach_category(cat)) {
                    enqueue_pending_category(cat);
                }
            }
        }
    }
    drain_pending_categories();
    pthread_mutex_unlock(&g_runtime_lock);

    /* Invoke +load on newly loaded classes that define their own +load */
    struct objc_selector load_sel = { "load", "v16@0:8" };
    for (struct objc_class **p = init->classes_start; p < init->classes_stop; p++) {
        struct objc_class *cls = *p;
        if (cls && !(class_set_info(cls, OBJC_CLASS_INFO_LOADED) & OBJC_CLASS_INFO_LOADED)) {
            if (cls->isa) {
                IMP load_imp = lookup_method_own_class(cls->isa, "load");
                if (load_imp) {
                    ((void (*)(id, SEL))(void *)load_imp)((id)cls, &load_sel);
                }
            }
        }
    }
}

/* --- Small-object (tagged pointer) classes --- */

static Class small_object_classes[8];

BOOL objc_registerSmallObjectClass_np(Class cls, uintptr_t mask) {
    if (mask == 0 || mask >= 8) {
        return NO;
    }
    __atomic_store_n(&small_object_classes[mask], cls, __ATOMIC_RELEASE);
    return YES;
}

static inline BOOL is_tagged_pointer(id obj) {
    return ((uintptr_t)obj & 7) != 0;
}

static inline Class get_object_class(id obj) {
    if (!obj) {
        return Nil;
    }
    uintptr_t tag = (uintptr_t)obj & 7;
    if (tag != 0) {
        return __atomic_load_n(&small_object_classes[tag], __ATOMIC_ACQUIRE);
    }
    /* object_setClass can change it, to a class which was made just before */
    return __atomic_load_n(&obj->isa, __ATOMIC_ACQUIRE);
}

/* --- Blocks runtime interop (libBlocksRuntime) --- */

#ifdef _WIN32
/* The classes are in the DLL. A file compiled with the declarations of Block.h (dllimport) gives its blocks the
   address of the array there; one without them that of the entry of the import table, which the import library gives
   the plain name for the global and stack classes. Both are blocks. */
__declspec(dllimport) extern void *_NSConcreteMallocBlock[];
__declspec(dllimport) extern void *_NSConcreteStackBlock[];
__declspec(dllimport) extern void *_NSConcreteGlobalBlock[];
extern void *__imp__NSConcreteStackBlock[];
extern void *__imp__NSConcreteGlobalBlock[];
#define IS_STACK_ISA(isa) ((isa) == (Class)_NSConcreteStackBlock || (isa) == (Class)__imp__NSConcreteStackBlock)
#define IS_GLOBAL_ISA(isa) ((isa) == (Class)_NSConcreteGlobalBlock || (isa) == (Class)__imp__NSConcreteGlobalBlock)
#else
extern void *_NSConcreteMallocBlock[];
extern void *_NSConcreteStackBlock[];
extern void *_NSConcreteGlobalBlock[];
#define IS_STACK_ISA(isa) ((isa) == (Class)_NSConcreteStackBlock)
#define IS_GLOBAL_ISA(isa) ((isa) == (Class)_NSConcreteGlobalBlock)
#endif
extern void *_Block_copy(const void *aBlock);
extern void _Block_release(const void *aBlock);

static inline BOOL is_malloc_block(id obj) {
    return obj && !is_tagged_pointer(obj) && obj->isa == (Class)_NSConcreteMallocBlock;
}

static inline BOOL is_stack_block(id obj) {
    return obj && !is_tagged_pointer(obj) && IS_STACK_ISA(obj->isa);
}

static inline BOOL is_any_block(id obj) {
    if (!obj || is_tagged_pointer(obj)) {
        return NO;
    }
    return obj->isa == (Class)_NSConcreteMallocBlock ||
           IS_STACK_ISA(obj->isa) ||
           IS_GLOBAL_ISA(obj->isa);
}

static id _cr_block_copy_imp(id self, SEL _cmd) {
    (void)_cmd;
    return (id)_Block_copy((const void *)self);
}

/* --- Method lookup --- */

static id unimplemented_method(id self, SEL _cmd, ...) {
    Class cls = get_object_class(self);
    fprintf(stderr, "[objc_runtime] unrecognized selector '%s' sent to class '%s'\n",
            _cmd && _cmd->name ? _cmd->name : "(null)",
            (cls && cls->name) ? cls->name : "(null)");
    abort();
}

static IMP lookup_method_own_class(Class cls, const char *target) {
    if (!cls || !target) {
        return NULL;
    }
    for (struct objc_method_list *ml = class_method_lists(cls); ml != NULL; ml = ml->next) {
        for (int32_t i = 0; i < ml->count; i++) {
            SEL m_sel = ml->methods[i].sel;
            /* (the first letter tells most names apart without a call of strcmp) */
            if (m_sel && m_sel->name &&
                (m_sel->name == target || (m_sel->name[0] == target[0] && strcmp(m_sel->name, target) == 0))) {
                return ml->methods[i].imp;
            }
        }
    }
    return NULL;
}

static IMP lookup_method_in_class(Class cls, SEL sel) {
    const char *target = (sel && sel->name) ? sel->name : NULL;
    if (!target) {
        return NULL;
    }
    for (Class c = cls; c != NULL; c = c->super_class) {
        IMP imp = lookup_method_own_class(c, target);
        if (imp) {
            return imp;
        }
    }
    return NULL;
}

/* --- The method cache of message sending --- */

/* Looking a method up compares names, class by class, so what was found is kept: a table per thread (no locks), direct
 * mapped by the class and the selector's name. The names of the selectors which are sent stay where they are for the
 * life of the program (the selectors themselves may be on a stack). That a method was not found is kept as well (a
 * null IMP): -respondsToSelector: asks for methods which are not there all the time, and the answer is a walk through
 * every method of the class and its superclasses. Every entry is outdated by a change of any method list. */
#define METHOD_CACHE_SIZE 2048

typedef struct {
    Class cls;
    const char *name;
    IMP imp;
    unsigned long generation;
} MethodCacheEntry;

/* Allocated by the first message of the thread, freed when the thread ends. (As a thread-local array it would be 64 KB of
 * every thread, also of those which send no message, and 64 KB of zeros in the file of a DLL.) */
static _Thread_local MethodCacheEntry *tls_method_cache;
static _Thread_local BOOL tls_thread_ended;

static pthread_key_t g_thread_key; /* only for its destructor, which runs when a thread with one of the buffers ends */
static pthread_once_t g_thread_key_once = PTHREAD_ONCE_INIT;

static void pool_thread_ended(void);

/* Objects which are released here send messages. Once the cache is gone, messages are looked up without one: the
 * destructors of other keys may still send some, and nothing would free another cache. */
static void thread_ended(void *unused) {
    (void)unused;
    pool_thread_ended();
    tls_thread_ended = YES;
    free(tls_method_cache);
    tls_method_cache = NULL;
}

static void create_thread_key(void) {
    if (pthread_key_create(&g_thread_key, thread_ended) != 0) {
        abort();
    }
}

/* Has thread_ended called at the end of this thread */
static BOOL watch_thread_end(void) {
    pthread_once(&g_thread_key_once, create_thread_key);
    return pthread_setspecific(g_thread_key, &g_thread_key) == 0; /* any value but NULL */
}

static inline size_t method_cache_index(Class cls, const char *name) {
    uintptr_t hash = ((uintptr_t)cls >> 4) * 31 + ((uintptr_t)name >> 2);
    return (hash ^ (hash >> 11)) & (METHOD_CACHE_SIZE - 1);
}

/* Out of line: the message which finds its method in the cache needs none of this */
__attribute__((noinline)) static IMP lookup_method_missed(Class cls, SEL sel) {
    if (!tls_method_cache && !tls_thread_ended && watch_thread_end()) {
        tls_method_cache = calloc(METHOD_CACHE_SIZE, sizeof(MethodCacheEntry));
    }
    /* read before looking: a method added meanwhile makes the entry outdated */
    unsigned long generation = __atomic_load_n(&g_method_generation, __ATOMIC_ACQUIRE);
    IMP imp = lookup_method_in_class(cls, sel);
    /* without memory for the cache it works, only slowly */
    if (tls_method_cache) {
        tls_method_cache[method_cache_index(cls, sel->name)] = (MethodCacheEntry){ cls, sel->name, imp, generation };
    }
    return imp;
}

static inline IMP lookup_method_cached(Class cls, SEL sel) {
    if (!sel || !sel->name) {
        return NULL;
    }
    const MethodCacheEntry *cache = tls_method_cache;
    if (__builtin_expect(cache != NULL, 1)) {
        const MethodCacheEntry *e = &cache[method_cache_index(cls, sel->name)];
        if (e->cls == cls && e->name == sel->name &&
            e->generation == __atomic_load_n(&g_method_generation, __ATOMIC_ACQUIRE)) {
            return e->imp;
        }
    }
    return lookup_method_missed(cls, sel);
}

const char *class_getMethodTypeEncoding(Class cls, SEL sel) {
    const char *target = (sel && sel->name) ? sel->name : NULL;
    if (!cls || !target) return NULL;
    for (Class c = cls; c != NULL; c = c->super_class) {
        for (struct objc_method_list *ml = class_method_lists(c); ml != NULL; ml = ml->next) {
            for (int32_t i = 0; i < ml->count; i++) {
                SEL m_sel = ml->methods[i].sel;
                if (m_sel && m_sel->name && strcmp(m_sel->name, target) == 0) {
                    return m_sel->types;
                }
            }
        }
    }
    return NULL;
}

Class object_setClass(id obj, Class cls) {
    if (!obj || is_tagged_pointer(obj) || !cls) return Nil;
    return __atomic_exchange_n(&obj->isa, cls, __ATOMIC_ACQ_REL);
}

Class objc_allocateClassPair(Class superclass, const char *name, size_t extraBytes) {
    if (!name || objc_getClass(name) != Nil) return Nil;
    if (superclass) resolve_class(superclass);

    struct objc_class *cls = (struct objc_class *)calloc(1, sizeof(struct objc_class));
    struct objc_class *meta = (struct objc_class *)calloc(1, sizeof(struct objc_class));
    if (!cls || !meta) {
        free(cls);
        free(meta);
        return Nil;
    }

    char *dupName = strdup(name);
    cls->isa = meta;
    cls->super_class = superclass;
    cls->name = dupName;
    cls->instance_size = (superclass ? superclass->instance_size : (int64_t)sizeof(void *)) + (int64_t)extraBytes;
    cls->info = OBJC_CLASS_INFO_RESOLVED | OBJC_CLASS_INFO_INITIALIZED;

    meta->isa = superclass && superclass->isa ? superclass->isa->isa : meta;
    meta->super_class = superclass ? superclass->isa : cls;
    meta->name = dupName;
    meta->instance_size = (int64_t)sizeof(struct objc_class);
    meta->info = OBJC_CLASS_INFO_META | OBJC_CLASS_INFO_RESOLVED | OBJC_CLASS_INFO_INITIALIZED;

    return cls;
}

void objc_registerClassPair(Class cls) {
    if (cls) {
        pthread_mutex_lock(&g_runtime_lock);
        register_class_locked(cls);
        pthread_mutex_unlock(&g_runtime_lock);
    }
}

BOOL class_addMethod(Class cls, SEL name, IMP imp, const char *types) {
    if (!cls || !name || !name->name || !imp) return NO;
    struct objc_method_list *ml = (struct objc_method_list *)calloc(
        1, sizeof(struct objc_method_list) + sizeof(struct objc_method));
    struct objc_selector *sel = (struct objc_selector *)calloc(1, sizeof(struct objc_selector));
    if (!ml || !sel) {
        free(ml);
        free(sel);
        return NO;
    }
    sel->name = strdup(name->name);
    sel->types = types ? strdup(types) : "";
    ml->count = 1;
    ml->methods[0].imp = imp;
    ml->methods[0].sel = sel;
    ml->methods[0].types = sel->types;
    /* looking for the method and adding it is one step: of two threads adding it, one gets NO */
    pthread_mutex_lock(&g_runtime_lock);
    BOOL add = lookup_method_own_class(cls, name->name) == NULL;
    if (add) {
        publish_method_list(cls, ml);
    }
    pthread_mutex_unlock(&g_runtime_lock);
    if (!add) {
        free((void *)sel->name);
        if (types) {
            free((void *)sel->types);
        }
        free(sel);
        free(ml);
    }
    return add;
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

/* Runs +initialize, of the superclasses first, or waits for the thread which is running it. A message which the
 * +initialize of a class sends to that class goes on, on its own thread. */
static void initialize_class(Class cls) {
    if (cls->super_class) {
        initialize_class(cls->super_class);
    }

    pthread_mutex_lock(&g_initialize_lock);
    for (;;) {
        if (class_info(cls) & OBJC_CLASS_INFO_INITIALIZED) {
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

    if (cls->isa) {
        IMP init_imp = lookup_method_own_class(cls->isa, "initialize");
        if (init_imp) {
            struct objc_selector init_sel = { "initialize", "v16@0:8" };
            ((void (*)(id, SEL))(void *)init_imp)((id)cls, &init_sel);
        }
    }

    pthread_mutex_lock(&g_initialize_lock);
    struct initializing_class **link = &g_initializing;
    while (*link != &entry) {
        link = &(*link)->next;
    }
    *link = entry.next;
    class_set_info(cls, OBJC_CLASS_INFO_INITIALIZED);
    pthread_cond_broadcast(&g_initialize_done);
    pthread_mutex_unlock(&g_initialize_lock);
}

/* On the path of every message: for an initialized class it only reads the flags */
static inline void ensure_class_initialized(Class cls) {
    if (cls && !(class_info(cls) & (OBJC_CLASS_INFO_META | OBJC_CLASS_INFO_INITIALIZED))) {
        initialize_class(cls);
    }
}

/* A message which the class of the receiver has no method for goes to the object which its -forwardingTargetForSelector:
 * answers. (NSObject has no such method here: a class which forwards implements it.) */
static struct objc_selector g_forwarding_selector = { "forwardingTargetForSelector:", NULL };
/* objc_msgSend_*.S: keep the arguments, put the other receiver in, and send again */
extern void _objc_msgForward(void);
#ifdef __x86_64__
extern void _objc_msgForward_stret(void);
#endif

static IMP lookup_forwarding(Class cls) {
    return lookup_method_cached(cls, &g_forwarding_selector) ? (IMP)(void *)_objc_msgForward : (IMP)unimplemented_method;
}

IMP objc_runtime_lookup(id self, SEL sel) {
    if (!self) {
        return NULL;
    }
    if (is_any_block(self) && sel && sel->name &&
        (strcmp(sel->name, "copy") == 0 || strcmp(sel->name, "copyWithZone:") == 0)) {
        return (IMP)(void *)_cr_block_copy_imp;
    }
    Class cls = get_object_class(self);
    if (cls) {
        if (class_info(cls) & OBJC_CLASS_INFO_META) {
            ensure_class_initialized((Class)self);
        } else {
            ensure_class_initialized(cls);
        }
    }
    IMP imp = lookup_method_cached(cls, sel);
    return imp ? imp : lookup_forwarding(cls);
}

/* Used by _objc_msgForward: the object which gets a message in the place of self */
id objc_runtime_forward(id self, SEL sel) {
    IMP imp = lookup_method_cached(get_object_class(self), &g_forwarding_selector);
    id target = imp ? ((id (*)(id, SEL, SEL))(void *)imp)(self, &g_forwarding_selector, sel) : NULL;
    if (!target || target == self) {
        unimplemented_method(self, sel);
    }
    return target;
}

#ifdef __x86_64__
/* A method returning a struct in memory gets the result address before self and _cmd (aarch64 passes it in x8,
 * outside of the argument registers). */
static void unimplemented_method_stret(void *result, id self, SEL _cmd) {
    (void)result;
    unimplemented_method(self, _cmd);
}

/* Used by objc_msgSend_stret. */
IMP objc_runtime_lookup_stret(id self, SEL sel) {
    IMP imp = objc_runtime_lookup(self, sel);
    if (imp == (IMP)unimplemented_method) {
        return (IMP)(void *)unimplemented_method_stret;
    }
    return imp == (IMP)(void *)_objc_msgForward ? (IMP)(void *)_objc_msgForward_stret : imp;
}
#endif

IMP objc_msg_lookup_super(struct objc_super *super, SEL sel) {
    if (!super || !super->receiver) {
        return NULL;
    }
    IMP imp = lookup_method_cached(super->super_class, sel);
    return imp ? imp : (IMP)unimplemented_method;
}

/* Used by objc_msgSendSuper: the IMP for sel in super->super_class. The trampoline has checked that super and
 * its receiver are not nil, and replaces self with super->receiver before it jumps to the IMP. */
IMP objc_runtime_lookup_super(struct objc_super *super, SEL sel) {
    IMP imp = lookup_method_cached(super->super_class, sel);
    return imp ? imp : (IMP)unimplemented_method;
}

#ifdef __x86_64__
/* Used by objc_msgSendSuper_stret. */
IMP objc_runtime_lookup_super_stret(struct objc_super *super, SEL sel) {
    IMP imp = objc_runtime_lookup_super(super, sel);
    return imp == (IMP)unimplemented_method ? (IMP)(void *)unimplemented_method_stret : imp;
}
#endif

/* --- ARC side table (refcounts + zeroing weak references) --- */

typedef struct {
    id obj;
    intptr_t refcount; /* 0 = deallocating, >0 = live */
    uint8_t state;     /* 0 = empty, 1 = occupied, 2 = tombstone */
    struct WeakRef *weak; /* the zeroing weak references to the object, see objc_weak_table.h */
} RefEntry;

static pthread_mutex_t g_arc_lock = PTHREAD_MUTEX_INITIALIZER;
static RefEntry *g_ref_table = NULL;
static size_t g_ref_cap = 0;
static size_t g_ref_count = 0;
static size_t g_ref_tombstones = 0;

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
    g_ref_tombstones = 0;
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
    /* A tombstone ends no probe, so it fills the table like a live entry: at most 7/10 of the two together, which
       leaves empty slots. The table is rebuilt without the tombstones, at the same size if the live entries are
       less than half of that limit, else at twice the size. */
    if (g_ref_cap == 0) {
        ref_table_grow(256);
    } else if ((g_ref_count + g_ref_tombstones + 1) * 10 >= g_ref_cap * 7) {
        ref_table_grow((g_ref_count + 1) * 20 >= g_ref_cap * 7 ? g_ref_cap * 2 : g_ref_cap);
    }
    size_t mask = g_ref_cap - 1;
    size_t idx = hash_ptr(obj) & mask;
    size_t first_tombstone = (size_t)-1;
    for (;;) { /* ends at an empty slot: there is always one */
        RefEntry *e = &g_ref_table[idx];
        if (e->state == 0) {
            RefEntry *dst = e;
            if (first_tombstone != (size_t)-1) {
                dst = &g_ref_table[first_tombstone];
                g_ref_tombstones--;
            }
            dst->obj = obj;
            dst->refcount = 1;
            dst->state = 1;
            dst->weak = NULL;
            g_ref_count++;
            return;
        }
        if (e->state == 2 && first_tombstone == (size_t)-1) {
            first_tombstone = idx;
        }
        idx = (idx + 1) & mask;
    }
}

#include "objc_weak_table.h"

/* --- Core runtime API --- */

id class_createInstance(Class cls, size_t extraBytes) {
    if (!cls) {
        return nil;
    }
    resolve_class(cls);
    size_t size = (size_t)cls->instance_size + extraBytes;
    if (size < sizeof(struct objc_object)) {
        size = sizeof(struct objc_object);
    }
    struct objc_object *obj = (struct objc_object *)calloc(1, size);
    if (obj) {
        obj->isa = cls;
        pthread_mutex_lock(&g_arc_lock);
        ref_table_insert(obj);
        pthread_mutex_unlock(&g_arc_lock);
    }
    return obj;
}

static void run_cxx_destruct(id obj) {
    struct objc_selector sel = { ".cxx_destruct", "v16@0:8" };
    for (Class c = get_object_class(obj); c != NULL; c = c->super_class) {
        IMP dtor = lookup_method_own_class(c, ".cxx_destruct");
        if (dtor) {
            ((void (*)(id, SEL))(void *)dtor)(obj, &sel);
        }
    }
}

id object_dispose(id obj) {
    if (!obj || is_tagged_pointer(obj)) {
        return nil;
    }
    run_cxx_destruct(obj);
    /* An object which objc_release deallocates is out of the table already. One which is disposed of while it lives
       is taken out here (after its C++ destructors, as Apple's runtime clears the weak references): else its weak
       references would keep pointing to the freed memory, and a new object at the same address would find this
       entry instead of its own. */
    pthread_mutex_lock(&g_arc_lock);
    RefEntry *e = ref_table_find(obj);
    if (e) {
        e->state = 2; /* tombstone */
        g_ref_count--;
        g_ref_tombstones++;
        weak_clear_locked(e);
    }
    pthread_mutex_unlock(&g_arc_lock);
    free(obj);
    return nil;
}

Class object_getClass(id obj) {
    return get_object_class(obj);
}

const char *sel_getName(SEL sel) {
    return (sel && sel->name) ? sel->name : "";
}

BOOL sel_isEqual(SEL lhs, SEL rhs) {
    if (lhs == rhs) {
        return YES;
    }
    return lhs && rhs && lhs->name && rhs->name && strcmp(lhs->name, rhs->name) == 0;
}

/* --- Dynamic selector interning --- */

/* The selectors made at run time, one per name: an open addressing hash table by the name, with a lock of its own
   (not the one of the reference counts). Entries are never removed. */
static pthread_mutex_t g_sel_lock = PTHREAD_MUTEX_INITIALIZER;
static struct objc_selector **g_dyn_sels = NULL;
static size_t g_dyn_sel_count = 0;
static size_t g_dyn_sel_cap = 0; /* a power of 2, at most half full */

static size_t hash_name(const char *name) {
    size_t h = (size_t)1469598103934665603ULL; /* FNV-1a */
    for (const unsigned char *p = (const unsigned char *)name; *p; p++) {
        h = (h ^ *p) * (size_t)1099511628211ULL;
    }
    return h;
}

static void dyn_sels_grow_locked(void) {
    size_t new_cap = g_dyn_sel_cap ? g_dyn_sel_cap * 2 : 256;
    struct objc_selector **table = (struct objc_selector **)calloc(new_cap, sizeof(struct objc_selector *));
    if (!table) {
        abort();
    }
    for (size_t i = 0; i < g_dyn_sel_cap; i++) {
        struct objc_selector *sel = g_dyn_sels[i];
        if (sel) {
            size_t idx = hash_name(sel->name) & (new_cap - 1);
            while (table[idx]) {
                idx = (idx + 1) & (new_cap - 1);
            }
            table[idx] = sel;
        }
    }
    free(g_dyn_sels);
    g_dyn_sels = table;
    g_dyn_sel_cap = new_cap;
}

SEL sel_registerName(const char *name) {
    if (!name) {
        return NULL;
    }
    size_t hash = hash_name(name);
    pthread_mutex_lock(&g_sel_lock);
    if ((g_dyn_sel_count + 1) * 2 > g_dyn_sel_cap) {
        dyn_sels_grow_locked();
    }
    size_t idx = hash & (g_dyn_sel_cap - 1);
    while (g_dyn_sels[idx]) { /* ends at an empty slot: there is always one */
        if (strcmp(g_dyn_sels[idx]->name, name) == 0) {
            SEL found = g_dyn_sels[idx];
            pthread_mutex_unlock(&g_sel_lock);
            return found;
        }
        idx = (idx + 1) & (g_dyn_sel_cap - 1);
    }
    struct objc_selector *sel = (struct objc_selector *)malloc(sizeof(struct objc_selector));
    char *copy = strdup(name);
    if (!sel || !copy) {
        abort();
    }
    sel->name = copy;
    sel->types = NULL;
    g_dyn_sels[idx] = sel;
    g_dyn_sel_count++;
    pthread_mutex_unlock(&g_sel_lock);
    return sel;
}

const char *class_getName(Class cls) {
    return (cls && cls->name) ? cls->name : "";
}

Class *objc_copyClassList(unsigned int *outCount) {
    size_t count = __atomic_load_n(&g_registered_class_count, __ATOMIC_ACQUIRE);
    struct objc_class **classes = __atomic_load_n(&g_registered_classes, __ATOMIC_ACQUIRE);
    Class *list = count ? (Class *)malloc(count * sizeof(Class)) : NULL;
    if (list) {
        memcpy(list, classes, count * sizeof(Class));
    }
    if (outCount) {
        *outCount = list ? (unsigned int)count : 0;
    }
    return list;
}

size_t class_getInstanceSize(Class cls) {
    if (!cls) {
        return 0;
    }
    resolve_class(cls);
    return (size_t)cls->instance_size;
}

Ivar *class_copyIvarList(Class cls, unsigned int *outCount) {
    if (cls) {
        resolve_class(cls);
    }
    unsigned int count = cls && cls->ivars ? (unsigned int)cls->ivars->count : 0;
    Ivar *list = count ? (Ivar *)malloc(count * sizeof(Ivar)) : NULL;
    for (unsigned int i = 0; list && i < count; i++) {
        list[i] = &cls->ivars->ivars[i];
    }
    if (outCount) {
        *outCount = list ? count : 0;
    }
    return list;
}

const char *ivar_getName(Ivar ivar) {
    return ivar ? ivar->name : NULL;
}

const char *ivar_getTypeEncoding(Ivar ivar) {
    return ivar ? ivar->type : NULL;
}

ptrdiff_t ivar_getOffset(Ivar ivar) {
    return ivar && ivar->offset ? *ivar->offset : 0;
}

BOOL class_respondsToSelector(Class cls, SEL sel) {
    return cls && lookup_method_cached(cls, sel) != NULL ? YES : NO;
}

IMP class_getMethodImplementation(Class cls, SEL sel) {
    return cls ? lookup_method_cached(cls, sel) : NULL;
}

const char *protocol_getName(Protocol *protocol) {
    struct objc_protocol *p = (struct objc_protocol *)protocol;
    return (p && p->name) ? p->name : "";
}

static BOOL protocol_conforms_to(struct objc_protocol *p, const char *target_name) {
    if (!p || !target_name) {
        return NO;
    }
    if (p->name && strcmp(p->name, target_name) == 0) {
        return YES;
    }
    for (struct objc_protocol_list *pl = p->protocols; pl != NULL; pl = pl->next) {
        for (int64_t i = 0; i < pl->count; i++) {
            if (protocol_conforms_to(pl->list[i], target_name)) {
                return YES;
            }
        }
    }
    return NO;
}

BOOL class_conformsToProtocol(Class cls, Protocol *protocol) {
    struct objc_protocol *target = (struct objc_protocol *)protocol;
    if (!cls || !target || !target->name) {
        return NO;
    }
    for (Class c = cls; c != NULL; c = c->super_class) {
        for (struct objc_protocol_list *pl = class_protocol_lists(c); pl != NULL; pl = pl->next) {
            for (int64_t i = 0; i < pl->count; i++) {
                if (protocol_conforms_to(pl->list[i], target->name)) {
                    return YES;
                }
            }
        }
    }
    return NO;
}

/* --- @synchronized (recursive per-object mutex table) --- */

#include "objc_sync_table.h"

void objc_enumerationMutation(id obj) {
    /* (not %p, which is written without "0x" on Windows) */
    fprintf(stderr, "[objc_runtime] collection <%s: 0x%llx> was mutated while being enumerated\n",
            obj ? class_getName(get_object_class(obj)) : "(null)", (unsigned long long)(uintptr_t)obj);
    abort();
}

/* --- ARC reference counting --- */

id objc_retainBlock(id obj) {
    if (!obj) {
        return nil;
    }
    return (id)_Block_copy((const void *)obj);
}

/* Always returns `obj` itself, and so does not copy a stack block: the compiler relies on it. It uses the result and the
   argument as the same pointer, so with a heap copy as the result it writes the next block of a loop into that copy.
   Where a block has to outlive its scope, the compiler calls objc_retainBlock. */
id objc_retain(id obj) {
    if (!obj || is_tagged_pointer(obj) || is_stack_block(obj)) {
        return obj;
    }
    if (is_malloc_block(obj)) {
        return (id)_Block_copy((const void *)obj); /* counts one more reference, the pointer is the same */
    }
    pthread_mutex_lock(&g_arc_lock);
    RefEntry *e = ref_table_find(obj);
    if (e && e->refcount > 0) {
        e->refcount++;
    }
    pthread_mutex_unlock(&g_arc_lock);
    return obj;
}

void objc_release(id obj) {
    if (!obj || is_tagged_pointer(obj)) {
        return;
    }
    if (is_malloc_block(obj)) {
        _Block_release((const void *)obj);
        return;
    }
    BOOL should_dealloc = NO;
    pthread_mutex_lock(&g_arc_lock);
    RefEntry *e = ref_table_find(obj);
    if (e && e->refcount > 0) {
        e->refcount--;
        if (e->refcount == 0) {
            e->state = 2; /* tombstone */
            g_ref_count--;
            g_ref_tombstones++;
            weak_clear_locked(e);
            should_dealloc = YES;
        }
    }
    pthread_mutex_unlock(&g_arc_lock);

    if (should_dealloc) {
        struct objc_selector dealloc_sel = { "dealloc", "v16@0:8" };
        IMP imp = lookup_method_in_class(get_object_class(obj), &dealloc_sel);
        if (imp) {
            ((void (*)(id, SEL))(void *)imp)(obj, &dealloc_sel);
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
    /* A stack block is stored as it is (a block parameter in unoptimized code): it is neither retained nor released */
    *location = objc_retain(obj);
    objc_release(prev);
}

/* --- Thread-local @autoreleasepool --- */

typedef struct {
    id *items;
    size_t count;
    size_t cap;
} AutoreleaseStack;

static _Thread_local AutoreleaseStack tls_pool = { NULL, 0, 0 };

/* The thread ends: what was autoreleased outside of a pool is released, as Apple's runtime does, and the buffer goes.
 * An object released here may autorelease others: the loop takes them, too. */
static void pool_thread_ended(void) {
#ifndef _WIN32
    while (tls_pool.count > 0) {
        id obj = tls_pool.items[--tls_pool.count];
        if (obj) {
            objc_release(obj);
        }
    }
#endif
    /* On Windows the end of a thread which pthread_create did not start (a dispatch worker) is announced under the
     * loader lock, where no code of the program may run: such objects stay, only the buffer goes. */
    free(tls_pool.items);
    tls_pool = (AutoreleaseStack){ NULL, 0, 0 };
}

static void pool_push_item(id item) {
    if (!tls_pool.items) {
        watch_thread_end();
    }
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
    if (!obj || is_tagged_pointer(obj)) {
        return obj;
    }
    /* Only queue heap-tracked objects so static literals/classes don't bloat the pool. A heap block is not in the
       table (the Blocks runtime counts it), but it owns the +1 the pool has to give back: a block returned from a
       function is autoreleased by ARC and retained again by the caller, so without this every returned block kept
       one reference for ever and never ran its dispose helper (the objects it captured leaked). */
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
    if (is_tagged_pointer(obj)) {
        *location = obj;
        return obj;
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
    } else if (is_tagged_pointer(obj)) {
        *location = obj;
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
    if (obj && !is_tagged_pointer(obj)) {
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

/* --- Property accessors --- */

/* An atomic property is read and retained, or replaced, under a lock, so that a getter never retains a value which a
 * setter on another thread has just released (and freed). The locks are spin locks chosen by the address of the
 * property, like Apple's: what they guard is a few instructions and objc_retain, never code of the program (the old
 * value is released after the lock is given back). */
#define PROP_SPIN_COUNT 64

static struct {
    int locked;
    char pad[64 - sizeof(int)]; /* one cache line each */
} g_prop_spin[PROP_SPIN_COUNT];

static int *prop_spin_for(id *slot) {
    uintptr_t a = (uintptr_t)slot;
    return &g_prop_spin[((a >> 3) ^ (a >> 9)) & (PROP_SPIN_COUNT - 1)].locked;
}

static void prop_spin_lock(int *lock) {
    while (__atomic_exchange_n(lock, 1, __ATOMIC_ACQUIRE)) {
        while (__atomic_load_n(lock, __ATOMIC_RELAXED)) {
            sched_yield();
        }
    }
}

static void prop_spin_unlock(int *lock) {
    __atomic_store_n(lock, 0, __ATOMIC_RELEASE);
}

id objc_getProperty(id self, SEL _cmd, ptrdiff_t offset, BOOL isAtomic) {
    (void)_cmd;
    if (!self) {
        return nil;
    }
    id *slot = (id *)((char *)self + offset);
    if (!isAtomic) {
        return objc_autorelease(objc_retain(*slot));
    }
    int *lock = prop_spin_for(slot);
    prop_spin_lock(lock);
    id val = objc_retain(*slot);
    prop_spin_unlock(lock);
    return objc_autorelease(val);
}

/* Stores the value, which the caller has retained, and releases the old one */
static void set_property_value(id *slot, id value, BOOL atomic) {
    id prev;
    if (atomic) {
        int *lock = prop_spin_for(slot);
        prop_spin_lock(lock);
        prev = *slot;
        *slot = value;
        prop_spin_unlock(lock);
    } else {
        prev = *slot;
        *slot = value;
    }
    objc_release(prev);
}

/* A property outlives the scope of a stack block: the heap copy is stored, also when the property only retains */
static id retain_for_property(id value) {
    return is_stack_block(value) ? objc_retainBlock(value) : objc_retain(value);
}

static void set_property_copy(id self, id newValue, ptrdiff_t offset, BOOL atomic) {
    if (!self) {
        return;
    }
    id value = newValue;
    if (newValue) {
        struct objc_selector copy_sel = { "copy", "@16@0:8" };
        IMP copy_imp = lookup_method_in_class(get_object_class(newValue), &copy_sel);
        if (copy_imp) {
            value = copy_imp(newValue, &copy_sel);
        } else {
            /* blocks have no registered "copy" method */
            value = retain_for_property(value);
        }
    }
    set_property_value((id *)((char *)self + offset), value, atomic);
}

void objc_setProperty_atomic_copy(id self, SEL _cmd, id newValue, ptrdiff_t offset) {
    (void)_cmd;
    set_property_copy(self, newValue, offset, YES);
}

void objc_setProperty_nonatomic_copy(id self, SEL _cmd, id newValue, ptrdiff_t offset) {
    (void)_cmd;
    set_property_copy(self, newValue, offset, NO);
}

void objc_setProperty_atomic(id self, SEL _cmd, id newValue, ptrdiff_t offset) {
    (void)_cmd;
    if (self) {
        set_property_value((id *)((char *)self + offset), retain_for_property(newValue), YES);
    }
}

void objc_setProperty_nonatomic(id self, SEL _cmd, id newValue, ptrdiff_t offset) {
    (void)_cmd;
    if (self) {
        set_property_value((id *)((char *)self + offset), retain_for_property(newValue), NO);
    }
}

static pthread_mutex_t g_prop_struct_lock = PTHREAD_MUTEX_INITIALIZER;

void objc_getPropertyStruct(void *dest, const void *src, ptrdiff_t size, BOOL atomic, BOOL hasStrong) {
    (void)hasStrong;
    if (!dest || !src || size <= 0) return;
    if (atomic) pthread_mutex_lock(&g_prop_struct_lock);
    memcpy(dest, src, (size_t)size);
    if (atomic) pthread_mutex_unlock(&g_prop_struct_lock);
}

void objc_setPropertyStruct(void *dest, const void *src, ptrdiff_t size, BOOL atomic, BOOL hasStrong) {
    (void)hasStrong;
    if (!dest || !src || size <= 0) return;
    if (atomic) pthread_mutex_lock(&g_prop_struct_lock);
    memcpy(dest, src, (size_t)size);
    if (atomic) pthread_mutex_unlock(&g_prop_struct_lock);
}

void objc_copyStruct(void *dest, const void *src, ptrdiff_t size, BOOL atomic, BOOL hasStrong) {
    objc_getPropertyStruct(dest, src, size, atomic, hasStrong);
}

/* --- Exception personality stub (for ARC cleanup unwind tables) --- */

int __gnustep_objc_personality_v0(int version, int actions, uint64_t exceptionClass,
                                  void *exceptionObject, void *context) {
    (void)version;
    (void)actions;
    (void)exceptionClass;
    (void)exceptionObject;
    (void)context;
    return 8; /* _URC_CONTINUE_UNWIND */
}
