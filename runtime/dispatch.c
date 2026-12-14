#include <dispatch/dispatch.h>
#include <Block.h>
#include <glib.h>
#include <pthread.h>
#include <stdlib.h>

struct dispatch_queue_s {
    int is_main;
};

static struct dispatch_queue_s g_main_queue = { 1 };
static struct dispatch_queue_s g_global_queue = { 0 };

dispatch_queue_t dispatch_get_main_queue(void) {
    return &g_main_queue;
}

dispatch_queue_t dispatch_get_global_queue(long identifier, unsigned long flags) {
    (void)identifier;
    (void)flags;
    return &g_global_queue;
}

static gboolean _cr_dispatch_main_trampoline(gpointer user_data) {
    dispatch_block_t block = (dispatch_block_t)user_data;
    block();
    Block_release(block);
    return G_SOURCE_REMOVE;
}

static void *_cr_dispatch_thread_trampoline(void *arg) {
    dispatch_block_t block = (dispatch_block_t)arg;
    block();
    Block_release(block);
    return NULL;
}

void dispatch_async(dispatch_queue_t queue, dispatch_block_t block) {
    if (!queue || !block) {
        return;
    }
    dispatch_block_t copied = Block_copy(block);
    if (queue->is_main) {
        g_idle_add(_cr_dispatch_main_trampoline, (gpointer)copied);
    } else {
        pthread_t tid;
        pthread_attr_t attr;
        pthread_attr_init(&attr);
        pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
        if (pthread_create(&tid, &attr, _cr_dispatch_thread_trampoline, (void *)copied) != 0) {
            Block_release(copied);
        }
        pthread_attr_destroy(&attr);
    }
}
