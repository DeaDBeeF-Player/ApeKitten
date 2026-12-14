#include <cairo.h>
#include <gtk/gtk.h>
#include <stdio.h>

/*
 * Captures the X11 root window on the current DISPLAY using GDK + Cairo
 * and writes it directly to a PNG via cairo_surface_write_to_png.
 */
int main(int argc, char *argv[]) {
    if (argc < 2) {
        fprintf(stderr, "Usage: %s <output.png>\n", argv[0]);
        return 1;
    }

    gtk_init(&argc, &argv);

    GdkWindow *root = gdk_get_default_root_window();
    if (!root) {
        fprintf(stderr, "Failed to get default root window\n");
        return 1;
    }

    int width = gdk_window_get_width(root);
    int height = gdk_window_get_height(root);

    cairo_surface_t *surface = cairo_image_surface_create(CAIRO_FORMAT_RGB24, width, height);
    cairo_t *cr = cairo_create(surface);
    gdk_cairo_set_source_window(cr, root, 0, 0);
    cairo_paint(cr);
    cairo_destroy(cr);

    cairo_status_t status = cairo_surface_write_to_png(surface, argv[1]);
    cairo_surface_destroy(surface);

    if (status != CAIRO_STATUS_SUCCESS) {
        fprintf(stderr, "Failed to write PNG: %s\n", cairo_status_to_string(status));
        return 1;
    }

    printf("Saved %dx%d screenshot to %s\n", width, height, argv[1]);
    return 0;
}
