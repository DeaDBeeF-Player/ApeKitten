#include <objc/runtime.h>
#include <pthread.h>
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

#define OBJC_CLASS_INFO_META     (1ULL << 0)
#define OBJC_CLASS_INFO_RESOLVED (1ULL << 4)

struct objc_class {
    struct objc_class *isa;
    struct objc_class *super_class;
    const char *name;
    int64_t version;
    uint64_t info;
    int64_t instance_size;
    struct objc_ivar_list *ivars;
    struct objc_method_list *methods;
    void *dtable;
    struct objc_class *subclass_list;
    struct objc_class *sibling_class;
    void *protocols;
    void *gc_object_type;
    uint64_t abi_version;
    void *ivar_offsets;
    int64_t extra_data;
    void *properties;
};

struct objc_super {
    id receiver;
    Class super_class;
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

/* --- Class resolution --- */

static void resolve_class(struct objc_class *cls) {
    if (!cls || (cls->info & OBJC_CLASS_INFO_RESOLVED)) {
        return;
    }

    int64_t super_size = 0;
    if (cls->super_class) {
        resolve_class(cls->super_class);
        super_size = cls->super_class->instance_size;
    }

    int64_t own_size = cls->instance_size < 0 ? -cls->instance_size : cls->instance_size;
    cls->instance_size = super_size + own_size;

    if (cls->ivars && super_size > 0) {
        for (int32_t i = 0; i < cls->ivars->count; i++) {
            if (cls->ivars->ivars[i].offset) {
                *(cls->ivars->ivars[i].offset) += (int32_t)super_size;
            }
        }
    }

    /* Wire up metaclass superclass chain */
    if (cls->isa) {
        if (cls->super_class) {
            cls->isa->super_class = cls->super_class->isa;
        } else {
            /* Root metaclass inherits from root class */
            cls->isa->super_class = cls;
        }
    }

    cls->info |= OBJC_CLASS_INFO_RESOLVED;
}

void __objc_load(struct objc_init_struct *init) {
    if (!init) {
        return;
    }
    for (struct objc_class **p = init->classes_start; p < init->classes_stop; p++) {
        if (*p) {
            resolve_class(*p);
        }
    }
}

/* --- Small-object (tagged pointer) classes --- */

static Class small_object_classes[8];

BOOL objc_registerSmallObjectClass_np(Class cls, uintptr_t mask) {
    if (mask == 0 || mask >= 8) {
        return NO;
    }
    small_object_classes[mask] = cls;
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
        return small_object_classes[tag];
    }
    return obj->isa;
}

/* --- Blocks runtime interop (libBlocksRuntime) --- */

extern void *_NSConcreteMallocBlock[];
extern void *_NSConcreteStackBlock[];
extern void *_NSConcreteGlobalBlock[];
extern void *_Block_copy(const void *aBlock);
extern void _Block_release(const void *aBlock);

static inline BOOL is_malloc_block(id obj) {
    return obj && !is_tagged_pointer(obj) && obj->isa == (Class)_NSConcreteMallocBlock;
}

static inline BOOL is_stack_block(id obj) {
    return obj && !is_tagged_pointer(obj) && obj->isa == (Class)_NSConcreteStackBlock;
}

static inline BOOL is_any_block(id obj) {
    if (!obj || is_tagged_pointer(obj)) {
        return NO;
    }
    return obj->isa == (Class)_NSConcreteMallocBlock ||
           obj->isa == (Class)_NSConcreteStackBlock ||
           obj->isa == (Class)_NSConcreteGlobalBlock;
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
    for (struct objc_method_list *ml = cls->methods; ml != NULL; ml = ml->next) {
        for (int32_t i = 0; i < ml->count; i++) {
            SEL m_sel = ml->methods[i].sel;
            if (m_sel && m_sel->name && strcmp(m_sel->name, target) == 0) {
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

IMP objc_runtime_lookup(id self, SEL sel) {
    if (!self) {
        return NULL;
    }
    if (is_any_block(self) && sel && sel->name && strcmp(sel->name, "copy") == 0) {
        return (IMP)(void *)_cr_block_copy_imp;
    }
    Class cls = get_object_class(self);
    IMP imp = lookup_method_in_class(cls, sel);
    return imp ? imp : (IMP)unimplemented_method;
}

IMP objc_msg_lookup_super(struct objc_super *super, SEL sel) {
    if (!super || !super->receiver) {
        return NULL;
    }
    IMP imp = lookup_method_in_class(super->super_class, sel);
    return imp ? imp : (IMP)unimplemented_method;
}

/* --- ARC side table (refcounts + zeroing weak references) --- */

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
    free(obj);
    return nil;
}

Class object_getClass(id obj) {
    return get_object_class(obj);
}

const char *sel_getName(SEL sel) {
    return (sel && sel->name) ? sel->name : "";
}

const char *class_getName(Class cls) {
    return (cls && cls->name) ? cls->name : "";
}

BOOL class_respondsToSelector(Class cls, SEL sel) {
    return lookup_method_in_class(cls, sel) != NULL ? YES : NO;
}

IMP class_getMethodImplementation(Class cls, SEL sel) {
    return lookup_method_in_class(cls, sel);
}

/* --- ARC reference counting --- */

id objc_retainBlock(id obj) {
    if (!obj) {
        return nil;
    }
    return (id)_Block_copy((const void *)obj);
}

id objc_retain(id obj) {
    if (!obj || is_tagged_pointer(obj)) {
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
            weak_clear_for_target_locked(obj);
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
    objc_retain(obj);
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
    if (!obj || is_tagged_pointer(obj)) {
        return obj;
    }
    /* Only queue heap-tracked objects so static literals/classes don't bloat the pool */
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

id objc_getProperty(id self, SEL _cmd, ptrdiff_t offset, BOOL isAtomic) {
    (void)_cmd;
    (void)isAtomic;
    if (!self) {
        return nil;
    }
    id val = *(id *)((char *)self + offset);
    return objc_autorelease(objc_retain(val));
}

static void set_property_copy(id self, id newValue, ptrdiff_t offset) {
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
            objc_retain(value);
        }
    }
    id *slot = (id *)((char *)self + offset);
    id prev = *slot;
    *slot = value;
    objc_release(prev);
}

void objc_setProperty_atomic_copy(id self, SEL _cmd, id newValue, ptrdiff_t offset) {
    (void)_cmd;
    set_property_copy(self, newValue, offset);
}

void objc_setProperty_nonatomic_copy(id self, SEL _cmd, id newValue, ptrdiff_t offset) {
    (void)_cmd;
    set_property_copy(self, newValue, offset);
}

void objc_setProperty_atomic(id self, SEL _cmd, id newValue, ptrdiff_t offset) {
    (void)_cmd;
    if (self) {
        objc_storeStrong((id *)((char *)self + offset), newValue);
    }
}

void objc_setProperty_nonatomic(id self, SEL _cmd, id newValue, ptrdiff_t offset) {
    (void)_cmd;
    if (self) {
        objc_storeStrong((id *)((char *)self + offset), newValue);
    }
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
