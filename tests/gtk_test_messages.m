/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Counts the messages of GTK, GDK and GLib (cr_test_count_messages in gtk_test_helpers.h). GTK writes them with
 * g_log_structured, which the handlers of g_log_set_handler do not see: only a writer function does.
 */
#include <string.h>
#include "gtk_test_helpers.h"

static int g_message_levels; /* GLogLevelFlags, 0: nothing is counted */
static int g_messages;

static const char *log_field(const GLogField *fields, gsize count, const char *key) {
    for (gsize i = 0; i < count; i++) {
        if (strcmp(fields[i].key, key) == 0 && fields[i].length < 0) return fields[i].value;
    }
    return "";
}

static GLogWriterOutput counting_writer(GLogLevelFlags level, const GLogField *fields, gsize count, gpointer data) {
    /* (what the test environment causes: no settings service and no session bus) */
    if ((level & g_atomic_int_get(&g_message_levels)) && strcmp(log_field(fields, count, "GLIB_DOMAIN"), "dconf") != 0 &&
        !strstr(log_field(fields, count, "MESSAGE"), "g_dbus_connection_emit_signal")) {
        g_atomic_int_inc(&g_messages);
    }
    return g_log_writer_default(level, fields, count, data);
}

void cr_test_count_messages(GLogLevelFlags levels) {
    /* (GLib lets a program set the function once) */
    static gsize installed;
    if (g_once_init_enter(&installed)) {
        g_log_set_writer_func(counting_writer, NULL, NULL);
        g_once_init_leave(&installed, 1);
    }
    g_atomic_int_set(&g_messages, 0);
    g_atomic_int_set(&g_message_levels, (int)levels);
}

int cr_test_counted_messages(void) {
    g_atomic_int_set(&g_message_levels, 0);
    return g_atomic_int_get(&g_messages);
}
