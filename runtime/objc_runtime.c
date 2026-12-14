#include <objc/runtime.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/*
 * Minimal stub Objective-C 2.0 runtime for Clang -fobjc-runtime=gnustep-2.0 -fobjc-arc.
 * - Class & non-fragile ivar resolution via __objc_load
 * - Dynamic message dispatch (objc_msgSend + objc_msg_lookup_super)
 * - ARC hooks are intentionally stubbed for now (no refcounting/dealloc yet).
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

/* --- Method lookup --- */

static id unimplemented_method(id self, SEL _cmd, ...) {
    Class cls = get_object_class(self);
    fprintf(stderr, "[objc_runtime] unrecognized selector '%s' sent to class '%s'\n",
            _cmd && _cmd->name ? _cmd->name : "(null)",
            (cls && cls->name) ? cls->name : "(null)");
    abort();
}

static IMP lookup_method_in_class(Class cls, SEL sel) {
    const char *target = (sel && sel->name) ? sel->name : NULL;
    if (!target) {
        return NULL;
    }
    for (Class c = cls; c != NULL; c = c->super_class) {
        for (struct objc_method_list *ml = c->methods; ml != NULL; ml = ml->next) {
            for (int32_t i = 0; i < ml->count; i++) {
                SEL m_sel = ml->methods[i].sel;
                if (m_sel && m_sel->name && strcmp(m_sel->name, target) == 0) {
                    return ml->methods[i].imp;
                }
            }
        }
    }
    return NULL;
}

IMP objc_runtime_lookup(id self, SEL sel) {
    if (!self) {
        return NULL;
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
    }
    return obj;
}

id object_dispose(id obj) {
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

/* --- ARC stubs (no-op refcounting for now) --- */

id objc_retain(id obj) {
    return obj;
}

void objc_release(id obj) {
    (void)obj;
}

id objc_autorelease(id obj) {
    return obj;
}

id objc_retainAutorelease(id obj) {
    return obj;
}

id objc_retainAutoreleaseReturnValue(id obj) {
    return obj;
}

id objc_retainAutoreleasedReturnValue(id obj) {
    return obj;
}

id objc_autoreleaseReturnValue(id obj) {
    return obj;
}

void objc_storeStrong(id *location, id obj) {
    if (location) {
        *location = obj;
    }
}

void *objc_autoreleasePoolPush(void) {
    return NULL;
}

void objc_autoreleasePoolPop(void *pool) {
    (void)pool;
}

/* --- Property accessors --- */

id objc_getProperty(id self, SEL _cmd, ptrdiff_t offset, BOOL isAtomic) {
    (void)_cmd;
    (void)isAtomic;
    if (!self) {
        return nil;
    }
    return *(id *)((char *)self + offset);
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
        }
    }
    *(id *)((char *)self + offset) = value;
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
        *(id *)((char *)self + offset) = newValue;
    }
}

void objc_setProperty_nonatomic(id self, SEL _cmd, id newValue, ptrdiff_t offset) {
    (void)_cmd;
    if (self) {
        *(id *)((char *)self + offset) = newValue;
    }
}
