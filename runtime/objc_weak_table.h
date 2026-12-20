/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The table of the zeroing weak references, shared by both runtimes. A reference is found by its location in a hash
 * table, and is in the list of the object it refers to, so that storing, destroying and clearing a reference takes
 * constant time, however many weak references there are (every view of a window has several).
 *
 * To be included after RefEntry (which has the member "struct WeakRef *weak", the head of the list), hash_ptr() and
 * ref_table_find(). All functions are to be called with g_arc_lock held.
 */

#ifndef OBJC_WEAK_TABLE_H
#define OBJC_WEAK_TABLE_H

typedef struct WeakRef {
    id *location;
    id target;
    struct WeakRef *bucket_next; /* the next reference in the same bucket of g_weak_buckets */
    struct WeakRef *prev;        /* the list of the references to the target */
    struct WeakRef *next;
} WeakRef;

static WeakRef **g_weak_buckets = NULL;
static size_t g_weak_bucket_count = 0; /* a power of 2 */
static size_t g_weak_count = 0;

static size_t weak_bucket_index(id *location, size_t bucket_count) {
    return hash_ptr((id)location) & (bucket_count - 1);
}

static void weak_buckets_grow(void) {
    size_t new_count = g_weak_bucket_count ? g_weak_bucket_count * 2 : 64;
    WeakRef **buckets = (WeakRef **)calloc(new_count, sizeof(WeakRef *));
    if (!buckets) {
        abort();
    }
    for (size_t i = 0; i < g_weak_bucket_count; i++) {
        WeakRef *ref = g_weak_buckets[i];
        while (ref) {
            WeakRef *next = ref->bucket_next;
            size_t idx = weak_bucket_index(ref->location, new_count);
            ref->bucket_next = buckets[idx];
            buckets[idx] = ref;
            ref = next;
        }
    }
    free(g_weak_buckets);
    g_weak_buckets = buckets;
    g_weak_bucket_count = new_count;
}

static void weak_bucket_remove(WeakRef *ref) {
    WeakRef **link = &g_weak_buckets[weak_bucket_index(ref->location, g_weak_bucket_count)];
    while (*link != ref) {
        link = &(*link)->bucket_next;
    }
    *link = ref->bucket_next;
    g_weak_count--;
}

static void weak_unregister_locked(id *location) {
    if (g_weak_count == 0) {
        return;
    }
    WeakRef *ref = g_weak_buckets[weak_bucket_index(location, g_weak_bucket_count)];
    while (ref && ref->location != location) {
        ref = ref->bucket_next;
    }
    if (!ref) {
        return;
    }
    weak_bucket_remove(ref);
    if (ref->next) {
        ref->next->prev = ref->prev;
    }
    if (ref->prev) {
        ref->prev->next = ref->next;
    } else {
        RefEntry *e = ref_table_find(ref->target);
        if (e && e->weak == ref) {
            e->weak = ref->next;
        }
    }
    free(ref);
}

/* The target must be in the reference count table */
static void weak_register_locked(id *location, id target) {
    weak_unregister_locked(location);
    RefEntry *e = ref_table_find(target);
    if (!e) {
        return;
    }
    if (g_weak_count >= g_weak_bucket_count) {
        weak_buckets_grow();
    }
    WeakRef *ref = (WeakRef *)malloc(sizeof(WeakRef));
    if (!ref) {
        abort();
    }
    size_t idx = weak_bucket_index(location, g_weak_bucket_count);
    ref->location = location;
    ref->target = target;
    ref->bucket_next = g_weak_buckets[idx];
    g_weak_buckets[idx] = ref;
    ref->prev = NULL;
    ref->next = e->weak;
    if (e->weak) {
        e->weak->prev = ref;
    }
    e->weak = ref;
    g_weak_count++;
}

/* Sets the references to the object of the entry to nil. The entry may already be a tombstone. */
static void weak_clear_locked(RefEntry *e) {
    WeakRef *ref = e->weak;
    e->weak = NULL;
    while (ref) {
        WeakRef *next = ref->next;
        weak_bucket_remove(ref);
        *ref->location = nil;
        free(ref);
        ref = next;
    }
}

#endif
