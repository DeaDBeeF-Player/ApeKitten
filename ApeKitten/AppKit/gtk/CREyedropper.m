/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The eyedropper of the colour panel (backend/_crb_panel.h), the same for both versions of GTK.
 * On X11 a window over all screens shows what was on them when it was opened, with the lens of _CREyedropper.m at the
 * pointer. It has a connection to the X server of its own, so GTK does not see its events, and it takes the pointer
 * and the keyboard for itself (_cr_x11.h).
 * On Wayland a program cannot see the screen: the desktop portal lets the user pick a colour with the desktop's own
 * means (org.freedesktop.portal.Screenshot, PickColor). Without such a portal there is no eyedropper.
 */

#import "_cr_internal_gtk.h"
#import "../backend/_crb_panel.h"
#import "../_CREyedropper.h"
#import "_cr_x11.h"
#include <dlfcn.h>
#include <glib-unix.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define PORTAL_NAME "org.freedesktop.portal.Desktop"
#define PORTAL_PATH "/org/freedesktop/portal/desktop"
#define PORTAL_SCREENSHOT "org.freedesktop.portal.Screenshot"
#define PORTAL_REQUEST "org.freedesktop.portal.Request"

static void (^g_done)(BOOL picked, _CRColorRGB rgb);

/* Ends it with an answer; the X11 part or the portal's has been taken down before */
static void _cr_answer(BOOL picked, _CRColorRGB rgb) {
    void (^done)(BOOL, _CRColorRGB) = g_done;
    g_done = nil;
    if (done) done(picked, rgb);
}

/* --- X11 --- */

typedef struct {
#define FIELD(result, name, arguments) result (*name) arguments;
    _CR_X11_FUNCTIONS(FIELD)
#undef FIELD
} _CRXlib;

static _CRXlib X;

static BOOL _cr_x11_load(void) {
    static int state; /* 1: there, -1: not */
    if (state) return state > 0;
    state = -1;
    void *lib = dlopen("libX11.so.6", RTLD_LAZY);
    if (!lib) return NO;
#define LOOK_UP(result, name, arguments) \
    *(void **)&X.name = dlsym(lib, #name); \
    if (!X.name) return NO;
    _CR_X11_FUNCTIONS(LOOK_UP)
#undef LOOK_UP
    state = 1;
    return YES;
}

static struct {
    void *display;
    _CRXID window;
    _CRXImage *image; /* over the pixels of the picture */
    guint source;
    BOOL pressed;
} g_x;
static _CREyedropperPicture *g_picture;

static int _cr_shift(unsigned long mask) {
    int shift = 0;
    while (mask && !(mask & 1)) {
        mask >>= 1;
        shift++;
    }
    return shift;
}

/* What the root window shows: all the screens. NULL if it cannot be read, or has not 8 bits per colour. */
static uint32_t *_cr_x11_pixels(void *display, _CRXID root, int width, int height) {
    _CRXImage *image = X.XGetImage(display, root, 0, 0, (unsigned)width, (unsigned)height, ~0UL, _CRXZPixmap);
    if (!image) return NULL;
    uint32_t *pixels = NULL;
    int r = _cr_shift(image->red_mask), g = _cr_shift(image->green_mask), b = _cr_shift(image->blue_mask);
    if (image->bits_per_pixel == 32 && image->red_mask >> r == 255 && image->green_mask >> g == 255 &&
        image->blue_mask >> b == 255) {
        pixels = malloc((size_t)width * (size_t)height * 4);
    }
    for (int y = 0; pixels && y < height; y++) {
        const uint32_t *from = (const uint32_t *)(void *)(image->data + (size_t)y * (size_t)image->bytes_per_line);
        uint32_t *to = pixels + (size_t)y * (size_t)width;
        for (int x = 0; x < width; x++) {
            uint32_t p = image->byte_order == (G_BYTE_ORDER == G_BIG_ENDIAN) ? from[x] : GUINT32_SWAP_LE_BE(from[x]);
            to[x] = ((p >> r) & 255) << 16 | ((p >> g) & 255) << 8 | ((p >> b) & 255);
        }
    }
    image->f.destroy_image(image);
    return pixels;
}

static void _cr_x11_put(NSRect r) {
    r = NSIntersectionRect(r, NSMakeRect(0, 0, g_picture.width, g_picture.height));
    if (NSIsEmptyRect(r)) return;
    int x = (int)r.origin.x, y = (int)r.origin.y;
    X.XPutImage(g_x.display, g_x.window, X.XDefaultGC(g_x.display, X.XDefaultScreen(g_x.display)), g_x.image, x, y, x, y,
                (unsigned)r.size.width, (unsigned)r.size.height);
}

/* The lens goes to a pixel of the root window. GDK's screens are in points, which are the same number of pixels on all
   screens of an X server. */
static void _cr_x11_move(int x, int y) {
    double scale = 1;
    NSRect screen = NSMakeRect(0, 0, g_picture.width, g_picture.height);
    NSArray<NSScreen *> *screens = [NSScreen screens];
    double primary = screens.count ? NSMaxY(screens[0].frame) : 0;
    for (NSScreen *s in screens) {
        double k = s.backingScaleFactor;
        NSRect f = s.frame;
        NSRect pixels = NSMakeRect(f.origin.x * k, (primary - NSMaxY(f)) * k, f.size.width * k, f.size.height * k);
        if (s == screens[0]) scale = k;
        if (!NSPointInRect(NSMakePoint(x + 0.5, y + 0.5), pixels)) continue;
        scale = k;
        screen = pixels;
        break;
    }
    _cr_x11_put([g_picture moveLensToX:x y:y scale:scale screen:screen]);
}

static void _cr_x11_close(void) {
    if (!g_x.display) return;
    if (g_x.source) g_source_remove(g_x.source);
    if (g_x.image) {
        g_x.image->data = NULL; /* (the picture's) */
        g_x.image->f.destroy_image(g_x.image);
    }
    if (g_x.window) X.XDestroyWindow(g_x.display, g_x.window);
    X.XCloseDisplay(g_x.display); /* (its grabs end with it) */
    memset(&g_x, 0, sizeof(g_x));
}

static void _cr_x11_finish(BOOL picked, int x, int y) {
    _CRColorRGB rgb = [g_picture colorAtX:x y:y];
    _cr_x11_close();
    g_picture = nil;
    _cr_answer(picked, rgb);
}

/* Handles what has arrived; the last motion counts for many */
static void _cr_x11_events(void) {
    BOOL moved = NO;
    int x = 0, y = 0;
    while (X.XPending(g_x.display) > 0) {
        _CRXEvent event;
        X.XNextEvent(g_x.display, &event);
        switch (event.type) {
        case _CRXExpose:
            _cr_x11_put(NSMakeRect(event.expose.x, event.expose.y, event.expose.width, event.expose.height));
            break;
        case _CRXMotionNotify:
            moved = YES;
            x = event.input.x_root;
            y = event.input.y_root;
            break;
        case _CRXButtonPress:
            if (event.input.code == 1) g_x.pressed = YES;
            break;
        case _CRXButtonRelease: /* here, for the release not to reach what is below */
            if (event.input.code == 1 && g_x.pressed) {
                _cr_x11_finish(YES, event.input.x_root, event.input.y_root);
                return;
            }
            if (event.input.code == 3) {
                _cr_x11_finish(NO, 0, 0);
                return;
            }
            break;
        case _CRXKeyPress:
            if (X.XLookupKeysym(&event, 0) == _CRXKeyEscape) {
                _cr_x11_finish(NO, 0, 0);
                return;
            }
            break;
        default:
            break;
        }
    }
    if (moved) _cr_x11_move(x, y);
    X.XSync(g_x.display, 0);
}

static gboolean _cr_x11_readable(gint fd, GIOCondition condition, gpointer data) {
    (void)fd;
    (void)data;
    @autoreleasepool {
        if (condition & (G_IO_HUP | G_IO_ERR)) {
            g_x.source = 0;
            _cr_x11_finish(NO, 0, 0);
            return G_SOURCE_REMOVE;
        }
        do {
            _cr_x11_events();
            /* (XSync may have read more, which the descriptor does not tell) */
        } while (g_x.display && X.XPending(g_x.display) > 0);
    }
    return g_x.display ? G_SOURCE_CONTINUE : G_SOURCE_REMOVE;
}

static _CRXID _cr_x11_no_cursor(void *display, _CRXID root) {
    static const char nothing[1] = { 0 };
    _CRXColor black = { 0 };
    _CRXID bitmap = X.XCreateBitmapFromData(display, root, nothing, 1, 1);
    return X.XCreatePixmapCursor(display, bitmap, bitmap, &black, &black, 0, 0);
}

static BOOL _cr_x11_start(void) {
    if (!_cr_x11_load()) return NO;
    void *display = X.XOpenDisplay(gdk_display_get_name(gdk_display_get_default()));
    if (!display) return NO;
    g_x.display = display;
    int screen = X.XDefaultScreen(display), width = X.XDisplayWidth(display, screen), height = X.XDisplayHeight(display, screen);
    _CRXID root = X.XRootWindow(display, screen);
    uint32_t *pixels = _cr_x11_pixels(display, root, width, height);
    g_picture = pixels ? [[_CREyedropperPicture alloc] initWithPixels:pixels width:width height:height] : nil;
    if (g_picture) {
        g_x.image = X.XCreateImage(display, X.XDefaultVisual(display, screen), (unsigned)X.XDefaultDepth(display, screen),
                                   _CRXZPixmap, 0, (char *)g_picture.pixels, (unsigned)width, (unsigned)height, 32, width * 4);
    }
    /* (every visual with 8 bits per colour in use has red in the high byte; another one would show wrong colours) */
    if (!g_x.image || g_x.image->bits_per_pixel != 32 || g_x.image->red_mask != 0xff0000) {
        _cr_x11_close();
        g_picture = nil;
        return NO;
    }
    g_x.image->byte_order = G_BYTE_ORDER == G_BIG_ENDIAN;
    _CRXID cursor = _cr_x11_no_cursor(display, root);
    _CRXSetWindowAttributes attributes = { 0 };
    attributes.override_redirect = 1;
    attributes.cursor = cursor;
    attributes.event_mask = _CRXExposureMask | _CRXKeyPressMask | _CRXButtonPressMask | _CRXButtonReleaseMask | _CRXPointerMotionMask;
    g_x.window = X.XCreateWindow(display, root, 0, 0, (unsigned)width, (unsigned)height, 0, 0, _CRXInputOutput, NULL,
                                 _CRXCWBackPixmap | _CRXCWOverrideRedirect | _CRXCWEventMask | _CRXCWCursor, &attributes);
    X.XMapRaised(display, g_x.window);
    X.XSync(display, 0);
    /* another program, or the press which started this, may still hold them for a moment */
    int pointer = -1, keyboard = -1;
    for (int i = 0; i < 25 && (pointer != _CRXGrabSuccess || keyboard != _CRXGrabSuccess); i++) {
        if (i) g_usleep(10000);
        if (pointer != _CRXGrabSuccess) {
            pointer = X.XGrabPointer(display, g_x.window, 0, _CRXButtonPressMask | _CRXButtonReleaseMask | _CRXPointerMotionMask,
                                     _CRXGrabModeAsync, _CRXGrabModeAsync, 0, cursor, 0);
        }
        if (keyboard != _CRXGrabSuccess) {
            keyboard = X.XGrabKeyboard(display, g_x.window, 0, _CRXGrabModeAsync, _CRXGrabModeAsync, 0);
        }
    }
    if (pointer != _CRXGrabSuccess || keyboard != _CRXGrabSuccess) {
        _cr_x11_close();
        g_picture = nil;
        return NO;
    }
    _CRXID onRoot = 0, child = 0;
    int x = 0, y = 0, inX = 0, inY = 0;
    unsigned mask = 0;
    X.XQueryPointer(display, root, &onRoot, &child, &x, &y, &inX, &inY, &mask);
    g_x.source = g_unix_fd_add(X.XConnectionNumber(display), G_IO_IN | G_IO_HUP | G_IO_ERR, _cr_x11_readable, NULL);
    _cr_x11_move(x, y);
    _cr_x11_events();
    return YES;
}

/* --- The desktop portal --- */

GDBusConnection *_cr_gtk_eyedropper_test_bus; /* the tests' own one, instead of the session's */
static int g_portal;                          /* 1: it picks colours, -1: it does not or is not there, 0: not known */
static BOOL g_portalAsked;
static NSMutableArray *g_portalWaiting;       /* blocks to call when it is known */

static struct {
    GDBusConnection *bus;
    gchar *handle; /* of the request */
    guint signal;
    guint number;
} g_request;

/* Forgets what is known, for the tests */
void _cr_gtk_eyedropper_reset(void) {
    g_portal = 0;
    g_portalAsked = NO;
    g_portalWaiting = nil;
}

static BOOL _cr_on_wayland(void) {
    GdkDisplay *display = gdk_display_get_default();
    const char *name = g_getenv("WAYLAND_DISPLAY");
    /* (under XWayland the root window shows nothing of the other programs) */
    return (display && strcmp(G_OBJECT_TYPE_NAME(display), "GdkWaylandDisplay") == 0) || (name && *name);
}

static void _cr_portal_known(BOOL there) {
    g_portal = there ? 1 : -1;
    NSArray *waiting = g_portalWaiting;
    g_portalWaiting = nil;
    if (!there) return;
    for (void (^block)(void) in waiting) block();
}

static void _cr_portal_version(GObject *bus, GAsyncResult *result, gpointer data) {
    (void)data;
    @autoreleasepool {
        GVariant *answer = g_dbus_connection_call_finish(G_DBUS_CONNECTION(bus), result, NULL), *value = NULL;
        guint32 version = 0;
        if (answer) {
            g_variant_get(answer, "(v)", &value);
            if (value && g_variant_is_of_type(value, G_VARIANT_TYPE_UINT32)) version = g_variant_get_uint32(value);
            if (value) g_variant_unref(value);
            g_variant_unref(answer);
        }
        _cr_portal_known(version >= 2); /* (PickColor came with it) */
    }
}

static void _cr_portal_ask(GDBusConnection *bus) {
    g_dbus_connection_call(bus, PORTAL_NAME, PORTAL_PATH, "org.freedesktop.DBus.Properties", "Get",
                           g_variant_new("(ss)", PORTAL_SCREENSHOT, "version"), G_VARIANT_TYPE("(v)"),
                           G_DBUS_CALL_FLAGS_NONE, 5000, NULL, _cr_portal_version, NULL);
}

static void _cr_portal_bus(GObject *source, GAsyncResult *result, gpointer data) {
    (void)source;
    (void)data;
    @autoreleasepool {
        GDBusConnection *bus = g_bus_get_finish(result, NULL);
        if (!bus) {
            _cr_portal_known(NO);
            return;
        }
        _cr_portal_ask(bus);
        g_object_unref(bus);
    }
}

static void _cr_portal_close(void) {
    g_request.number++; /* (an answer which is still on its way is that of an old request) */
    if (!g_request.bus) return;
    if (g_request.signal) g_dbus_connection_signal_unsubscribe(g_request.bus, g_request.signal);
    g_request.signal = 0;
    g_free(g_request.handle);
    g_request.handle = NULL;
    g_object_unref(g_request.bus);
    g_request.bus = NULL;
}

static void _cr_portal_response(GDBusConnection *bus, const gchar *sender, const gchar *path, const gchar *interface,
                                const gchar *name, GVariant *parameters, gpointer data) {
    (void)bus; (void)sender; (void)path; (void)interface; (void)name; (void)data;
    @autoreleasepool {
        BOOL picked = NO;
        _CRColorRGB rgb = { 0, 0, 0 };
        if (g_variant_is_of_type(parameters, G_VARIANT_TYPE("(ua{sv})"))) {
            guint32 response = 1;
            GVariant *results = NULL;
            double r = 0, g = 0, b = 0;
            g_variant_get(parameters, "(u@a{sv})", &response, &results);
            if (response == 0 && g_variant_lookup(results, "color", "(ddd)", &r, &g, &b)) {
                picked = YES;
                rgb.r = (int)lround(fmax(0, fmin(1, r)) * 255);
                rgb.g = (int)lround(fmax(0, fmin(1, g)) * 255);
                rgb.b = (int)lround(fmax(0, fmin(1, b)) * 255);
            }
            g_variant_unref(results);
        }
        _cr_portal_close();
        _cr_answer(picked, rgb);
    }
}

static void _cr_portal_listen(const char *handle) {
    if (g_request.signal) g_dbus_connection_signal_unsubscribe(g_request.bus, g_request.signal);
    gchar *copy = g_strdup(handle);
    g_free(g_request.handle);
    g_request.handle = copy;
    g_request.signal = g_dbus_connection_signal_subscribe(g_request.bus, NULL, PORTAL_REQUEST, "Response", copy, NULL,
                                                          G_DBUS_SIGNAL_FLAGS_NO_MATCH_RULE, _cr_portal_response, NULL, NULL);
}

static void _cr_portal_called(GObject *bus, GAsyncResult *result, gpointer data) {
    @autoreleasepool {
        GVariant *answer = g_dbus_connection_call_finish(G_DBUS_CONNECTION(bus), result, NULL);
        if (GPOINTER_TO_UINT(data) == g_request.number) {
            if (!answer) {
                _cr_portal_close();
                _cr_answer(NO, (_CRColorRGB){ 0, 0, 0 });
            } else {
                /* old portals name the request themselves */
                const gchar *handle = NULL;
                g_variant_get(answer, "(&o)", &handle);
                if (strcmp(handle, g_request.handle) != 0) _cr_portal_listen(handle);
            }
        }
        if (answer) g_variant_unref(answer);
    }
}

static void _cr_portal_start(GDBusConnection *bus) {
    static guint count;
    g_request.bus = g_object_ref(bus);
    gchar *token = g_strdup_printf("apekitten_color_%u", ++count);
    /* the path of the request: the name of the program on the bus without the colon, with underscores for points */
    const gchar *unique = g_dbus_connection_get_unique_name(bus);
    gchar *sender = g_strdelimit(g_strdup(unique && *unique ? unique + 1 : ""), ".", '_');
    gchar *handle = g_strdup_printf(PORTAL_PATH "/request/%s/%s", sender, token);
    _cr_portal_listen(handle);
    GVariantBuilder options;
    g_variant_builder_init(&options, G_VARIANT_TYPE_VARDICT);
    g_variant_builder_add(&options, "{sv}", "handle_token", g_variant_new_string(token));
    g_dbus_connection_call(bus, PORTAL_NAME, PORTAL_PATH, PORTAL_SCREENSHOT, "PickColor",
                           g_variant_new("(sa{sv})", "", &options), G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NONE, -1,
                           NULL, _cr_portal_called, GUINT_TO_POINTER(g_request.number));
    g_free(handle);
    g_free(sender);
    g_free(token);
}

static void _cr_portal_bus_to_start(GObject *source, GAsyncResult *result, gpointer data) {
    (void)source;
    @autoreleasepool {
        GDBusConnection *bus = g_bus_get_finish(result, NULL);
        if (GPOINTER_TO_UINT(data) == g_request.number) {
            if (bus) _cr_portal_start(bus);
            else _cr_answer(NO, (_CRColorRGB){ 0, 0, 0 });
        }
        if (bus) g_object_unref(bus);
    }
}

/* --- For the panel --- */

BOOL _crb_eyedropper_available(void (^later)(void)) {
    GdkDisplay *display = gdk_display_get_default();
    if (!display) return NO;
    if (!_cr_on_wayland()) return strcmp(G_OBJECT_TYPE_NAME(display), "GdkX11Display") == 0 && _cr_x11_load();
    if (g_portal) return g_portal > 0;
    if (later) {
        if (!g_portalWaiting) g_portalWaiting = [NSMutableArray array];
        [g_portalWaiting addObject:[later copy]];
    }
    if (g_portalAsked) return NO;
    g_portalAsked = YES;
    if (_cr_gtk_eyedropper_test_bus) _cr_portal_ask(_cr_gtk_eyedropper_test_bus);
    else g_bus_get(G_BUS_TYPE_SESSION, NULL, _cr_portal_bus, NULL);
    return NO;
}

void _crb_eyedropper_start(CRWindowPeer owner, void (^done)(BOOL picked, _CRColorRGB rgb)) {
    (void)owner;
    _crb_eyedropper_cancel();
    g_done = [done copy];
    if (_cr_on_wayland()) {
        if (_cr_gtk_eyedropper_test_bus) _cr_portal_start(_cr_gtk_eyedropper_test_bus);
        else g_bus_get(G_BUS_TYPE_SESSION, NULL, _cr_portal_bus_to_start, GUINT_TO_POINTER(g_request.number));
    } else if (!_cr_x11_start()) {
        _cr_answer(NO, (_CRColorRGB){ 0, 0, 0 });
    }
}

void _crb_eyedropper_cancel(void) {
    if (g_x.display) {
        _cr_x11_finish(NO, 0, 0);
        return;
    }
    if (g_request.bus && g_request.handle) {
        g_dbus_connection_call(g_request.bus, PORTAL_NAME, g_request.handle, PORTAL_REQUEST, "Close", NULL, NULL,
                               G_DBUS_CALL_FLAGS_NONE, -1, NULL, NULL, NULL);
    }
    _cr_portal_close();
    _cr_answer(NO, (_CRColorRGB){ 0, 0, 0 });
}
