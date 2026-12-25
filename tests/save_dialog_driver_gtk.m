/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* save_dialog_driver.h with GTK's own dialog, the one which is shown where there is no portal */

#import "save_dialog_driver.h"
#import "gtk_test_helpers.h"

static GtkWidget *find_window(BOOL (^fits)(GtkWidget *window)) {
    GtkWidget *found = NULL;
    GList *toplevels = _cr_gtk_toplevels();
    for (GList *l = toplevels; l && !found; l = l->next) {
        if (gtk_widget_get_mapped(l->data) && fits(l->data)) found = l->data;
    }
    _cr_gtk_toplevels_free(toplevels);
    return found;
}

static GtkWidget *find_type(const char *name) {
    return find_window(^BOOL(GtkWidget *window) { return strcmp(G_OBJECT_TYPE_NAME(window), name) == 0; });
}

static const char *question_text(GtkWidget *window) {
    return g_object_get_data(G_OBJECT(window), "apekitten-alert-primary");
}

static GtkWidget *find_button(GtkWidget *w, const char *label) {
    if (_cr_gtk_test_is_button(w) && g_strcmp0(_cr_gtk_test_button_label(w), label) == 0) return w;
    for (GtkWidget *c = _cr_gtk_first_child(w); c; c = _cr_gtk_next_sibling(c)) {
        GtkWidget *found = find_button(c, label);
        if (found) return found;
    }
    return NULL;
}

static void respond(GtkWidget *dialog, int response) {
    G_GNUC_BEGIN_IGNORE_DEPRECATIONS
    gtk_dialog_response(GTK_DIALOG(dialog), response);
    G_GNUC_END_IGNORE_DEPRECATIONS
}

void *sd_dialog(void) {
    return find_type("GtkFileChooserDialog");
}

void sd_answer_dialog(void *dialog, BOOL save) {
    respond(dialog, save ? GTK_RESPONSE_ACCEPT : GTK_RESPONSE_CANCEL);
}

/* (GTK 3 leaves it to the panel) */
BOOL sd_dialog_asks(void) {
    return CR_GTK == 4;
}

/* The panel's question, or GTK's own: the name field of GTK 4 completes a name to that of the only file in the folder
   which begins with it ("test" to "test.abc"), so that the dialog itself asks about the right file */
void *sd_question(void) {
    return find_window(^BOOL(GtkWidget *window) { return question_text(window) != NULL; }) ?: find_type("GtkMessageDialog");
}

BOOL sd_question_fits(void *question, NSString *name) {
#if CR_GTK == 3
    /* the dialog stays open behind it */
    if (!sd_dialog() || gtk_window_get_transient_for(question) != sd_dialog()) return NO;
#endif
    const char *ours = question_text(question);
    if (ours) {
        NSString *text = [NSString stringWithFormat:@"“%@” already exists. Do you want to replace it?", name];
        return [@(ours) isEqualToString:text];
    }
    char *text = NULL;
    g_object_get(question, "text", &text, NULL);
    BOOL fits = text && strstr(text, name.UTF8String) != NULL;
    g_free(text);
    return fits;
}

void sd_answer_question(void *question, BOOL replace) {
    /* (with a mnemonic in GTK's own) */
    GtkWidget *button = find_button(question, replace ? "Replace" : "Cancel")
        ?: find_button(question, replace ? "_Replace" : "_Cancel");
    if (button) g_signal_emit_by_name(button, "clicked");
}

void sd_give_up(void) {
    GtkWidget *question = sd_question(), *dialog = sd_dialog();
    if (question) sd_answer_question(question, NO);
    else if (dialog) respond(dialog, GTK_RESPONSE_CANCEL);
}
