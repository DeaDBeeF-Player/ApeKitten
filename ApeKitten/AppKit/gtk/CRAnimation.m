/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * CRAnimation.m: the clock of the animations (backend/_crb_animation.h) for GTK 3 and 4: the frame clock of the window,
 * which follows the screen. It stands still for a window which is not on the screen, and then an animation would never end
 * and nobody would hear that it has: a slow timer goes on beside it.
 */

#import "_cr_internal_gtk.h"
#import "../backend/_crb_animation.h"

typedef struct {
    GtkWidget *widget; /* a weak pointer, NULL when it has gone */
    guint tick, timer;
    void *data;
} _CRFrames;

/* (the frame clock counts in the microseconds of g_get_monotonic_time, the clock of CACurrentMediaTime) */
static gboolean _cr_frames_tick_cb(GtkWidget *widget, GdkFrameClock *clock, gpointer data) {
    (void)widget;
    _CRAnimationFrame(((_CRFrames *)data)->data, (double)gdk_frame_clock_get_frame_time(clock) / G_USEC_PER_SEC);
    return G_SOURCE_CONTINUE;
}

static gboolean _cr_frames_timer_cb(gpointer data) {
    _CRAnimationFrame(((_CRFrames *)data)->data, (double)g_get_monotonic_time() / G_USEC_PER_SEC);
    return G_SOURCE_CONTINUE;
}

void *_crb_frames_start(CRWindowPeer window, void *data) {
    _CRFrames *frames = g_new0(_CRFrames, 1);
    frames->data = data;
    frames->widget = window ? _cr_window_peer_widget(window) : NULL;
    if (frames->widget) {
        g_object_add_weak_pointer(G_OBJECT(frames->widget), (gpointer *)&frames->widget);
        frames->tick = gtk_widget_add_tick_callback(frames->widget, _cr_frames_tick_cb, frames, NULL);
    }
    frames->timer = g_timeout_add(frames->widget ? 100 : 16, _cr_frames_timer_cb, frames);
    return frames;
}

BOOL _crb_animations_wanted(void) {
    GtkSettings *settings = gtk_settings_get_default();
    gboolean wanted = TRUE;
    if (settings) g_object_get(settings, "gtk-enable-animations", &wanted, NULL);
    return wanted ? YES : NO;
}

void _crb_frames_stop(void *handle) {
    _CRFrames *frames = handle;
    g_source_remove(frames->timer);
    if (frames->widget) {
        gtk_widget_remove_tick_callback(frames->widget, frames->tick);
        g_object_remove_weak_pointer(G_OBJECT(frames->widget), (gpointer *)&frames->widget);
    }
    g_free(frames);
}
