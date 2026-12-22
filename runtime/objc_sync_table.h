/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * @synchronized, shared by both runtimes: a recursive mutex per object, found by the object's address in a hash table.
 * An entry counts the threads which have entered it or wait to (once per objc_sync_enter, so a thread which enters
 * recursively counts more than once) and is removed when the last one leaves, so the table holds only the objects
 * which are locked now, not every object which was ever locked. Removed entries are kept for reuse, with their mutex.
 *
 * To be included after hash_ptr(). The table lock is never held while a thread waits for the mutex of an entry.
 */

#ifndef OBJC_SYNC_TABLE_H
#define OBJC_SYNC_TABLE_H

typedef struct SyncEntry {
    id obj;
    pthread_mutex_t mutex; /* recursive */
    size_t users;          /* the objc_sync_enter calls which have not left yet, holding or waiting */
    struct SyncEntry *next; /* the next entry in the same bucket, or in the list of the free ones */
} SyncEntry;

static pthread_mutex_t g_sync_lock = PTHREAD_MUTEX_INITIALIZER;
static SyncEntry **g_sync_buckets = NULL;
static size_t g_sync_bucket_count = 0; /* a power of 2 */
static size_t g_sync_count = 0;
static SyncEntry *g_sync_free = NULL;

/* What objc_sync_exit returns for an object which this thread has not entered (the value of Apple's runtime) */
#define SYNC_NOT_OWNING_THREAD_ERROR (-1)

static SyncEntry **sync_bucket_locked(id obj) {
    return &g_sync_buckets[hash_ptr(obj) & (g_sync_bucket_count - 1)];
}

static void sync_buckets_grow_locked(void) {
    size_t new_count = g_sync_bucket_count ? g_sync_bucket_count * 2 : 64;
    SyncEntry **buckets = (SyncEntry **)calloc(new_count, sizeof(SyncEntry *));
    if (!buckets) {
        abort();
    }
    for (size_t i = 0; i < g_sync_bucket_count; i++) {
        SyncEntry *e = g_sync_buckets[i];
        while (e) {
            SyncEntry *next = e->next;
            size_t idx = hash_ptr(e->obj) & (new_count - 1);
            e->next = buckets[idx];
            buckets[idx] = e;
            e = next;
        }
    }
    free(g_sync_buckets);
    g_sync_buckets = buckets;
    g_sync_bucket_count = new_count;
}

static SyncEntry *sync_find_locked(id obj) {
    if (g_sync_count == 0) {
        return NULL;
    }
    SyncEntry *e = *sync_bucket_locked(obj);
    while (e && e->obj != obj) {
        e = e->next;
    }
    return e;
}

int objc_sync_enter(id obj) {
    if (!obj) {
        return 0;
    }
    pthread_mutex_lock(&g_sync_lock);
    SyncEntry *e = sync_find_locked(obj);
    if (!e) {
        if (g_sync_count >= g_sync_bucket_count) {
            sync_buckets_grow_locked();
        }
        e = g_sync_free;
        if (e) {
            g_sync_free = e->next;
        } else {
            e = (SyncEntry *)malloc(sizeof(SyncEntry));
            if (!e) {
                abort();
            }
            pthread_mutexattr_t attr;
            pthread_mutexattr_init(&attr);
            pthread_mutexattr_settype(&attr, PTHREAD_MUTEX_RECURSIVE);
            pthread_mutex_init(&e->mutex, &attr);
            pthread_mutexattr_destroy(&attr);
        }
        e->obj = obj;
        e->users = 0;
        SyncEntry **bucket = sync_bucket_locked(obj);
        e->next = *bucket;
        *bucket = e;
        g_sync_count++;
    }
    e->users++;
    pthread_mutex_unlock(&g_sync_lock);
    /* the entry stays while it has users, this one included */
    return pthread_mutex_lock(&e->mutex);
}

int objc_sync_exit(id obj) {
    if (!obj) {
        return 0;
    }
    int result = 0;
    pthread_mutex_lock(&g_sync_lock);
    SyncEntry *e = sync_find_locked(obj);
    /* a recursive mutex refuses to be unlocked by a thread which does not hold it */
    if (!e || pthread_mutex_unlock(&e->mutex) != 0) {
        result = SYNC_NOT_OWNING_THREAD_ERROR;
    } else if (--e->users == 0) {
        SyncEntry **link = sync_bucket_locked(obj);
        while (*link != e) {
            link = &(*link)->next;
        }
        *link = e->next;
        g_sync_count--;
        e->obj = nil;
        e->next = g_sync_free;
        g_sync_free = e;
    }
    pthread_mutex_unlock(&g_sync_lock);
    return result;
}

/* The number of objects which are entered now (for the tests) */
size_t _objc_sync_entry_count(void) {
    pthread_mutex_lock(&g_sync_lock);
    size_t count = g_sync_count;
    pthread_mutex_unlock(&g_sync_lock);
    return count;
}

#endif
