/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Drag and drop of views, GTK 4: a GtkDropTarget on the widget of a view which registered types, and the GdkDrag of
 * -beginDraggingSessionWithItems:event:source:. The GTK 3 counterpart is gtk3/CRDnd.m.
 */

#import "../gtk/_cr_internal_gtk.h"

static GdkDragAction _cr_drag_op_to_gdk(NSDragOperation op) {
    if (op & NSDragOperationMove) return GDK_ACTION_MOVE;
    if (op & NSDragOperationCopy) return GDK_ACTION_COPY;
    if (op & NSDragOperationLink) return GDK_ACTION_LINK;
    if (op != NSDragOperationNone) return GDK_ACTION_COPY;
    return (GdkDragAction)0;
}

static GdkDragAction g_lastDropAction = GDK_ACTION_COPY;
/* What the view of this process answered to the drag the last time, as the operation (the GDK action is within what
   the drag offers, which can be less) */
static NSDragOperation g_lastDropOp = NSDragOperationNone;
/* What a view of this process answered to the drop of the drag which is over, for the end of the drag */
static NSDragOperation g_inProcessDropOp = NSDragOperationNone;

/* A drag of this process whose actions are less than the source allows within the application (it carries files for
   other programs and offers COPY to all of them: _CRDragContentProvider): its destinations of this process get the
   source's own mask, and the action tells nothing */
static BOOL _cr_drop_is_restricted(GtkDropTarget *target) {
    GdkDrop *drop = target ? gtk_drop_target_get_current_drop(target) : NULL;
    GdkDrag *drag = drop ? gdk_drop_get_drag(drop) : NULL;
    return drag && g_object_get_data(G_OBJECT(drag), "cr-restricted") != NULL;
}

/* The modifiers held during the drag: the state of the event the target is handling, and the keyboard's */
static GdkModifierType _cr_drop_modifiers(GtkDropTarget *target) {
    GdkModifierType state = gtk_event_controller_get_current_event_state(GTK_EVENT_CONTROLLER(target));
    GtkWidget *w = gtk_event_controller_get_widget(GTK_EVENT_CONTROLLER(target));
    GdkDisplay *disp = w ? gtk_widget_get_display(w) : NULL;
    GdkSeat *seat = disp ? gdk_display_get_default_seat(disp) : NULL;
    GdkDevice *kb = seat ? gdk_seat_get_keyboard(seat) : NULL;
    if (kb) state = (GdkModifierType)(state | gdk_device_get_modifier_state(kb));
    return state;
}

/* Shift (the GTK and Windows convention) or Command (as on macOS), without Control or Alt: the source's generic
   operation only, which a view that copies by default takes for a move */
static BOOL _cr_drop_is_move_key(GtkDropTarget *target) {
    if (!target) return NO;
    GdkModifierType state = _cr_drop_modifiers(target);
    return !(state & (GDK_CONTROL_MASK | GDK_ALT_MASK)) && (state & (GDK_SHIFT_MASK | GDK_SUPER_MASK));
}

static BOOL _cr_drop_is_copy(GtkDropTarget *target) {
    if (!target) return NO;
    if (_cr_drop_modifiers(target) & (GDK_CONTROL_MASK | GDK_ALT_MASK)) return YES;
    if (_cr_drop_is_restricted(target)) {
        if (_cr_drop_is_move_key(target)) return NO;
        /* a copy when the view answered a copy and nothing else */
        return g_lastDropOp != NSDragOperationNone && !(g_lastDropOp & (NSDragOperationMove | NSDragOperationGeneric));
    }
    GdkDrop *drop = gtk_drop_target_get_current_drop(target);
    if (drop) {
        GdkDrag *drag = gdk_drop_get_drag(drop);
        if (drag && gdk_drag_get_selected_action(drag) == GDK_ACTION_COPY) return YES;
        if (gdk_drop_get_actions(drop) == GDK_ACTION_COPY) return YES;
    }
    return NO;
}

/* A drag of another program: GDK has no GdkDrag of it in this process. Such a drag is only ever copied (a move
   would make the other program delete what the user dragged out of it), as on GTK 3 (gtk3/CRDnd.m). */
static BOOL _cr_drop_is_external(GtkDropTarget *target) {
    GdkDrop *drop = target ? gtk_drop_target_get_current_drop(target) : NULL;
    return drop && !gdk_drop_get_drag(drop);
}

/* Before the data is there the drag pasteboard names the types of the drop, with no data: what the views look at
   when they decide what to answer to draggingEntered: (a drag of another program only; an own drag has put its
   items on the pasteboard already) */
static void _cr_drop_declare_external_types(GtkDropTarget *target) {
    if (!_cr_drop_is_external(target)) return;
    GdkContentFormats *formats = gdk_drop_get_formats(gtk_drop_target_get_current_drop(target));
    if (!formats) return;
    NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    [pb clearContents];
    if (gdk_content_formats_contain_mime_type(formats, "text/uri-list") ||
        gdk_content_formats_contain_gtype(formats, GDK_TYPE_FILE_LIST)) {
        [pb setData:[NSData data] forType:NSPasteboardTypeFileURL];
        [pb setData:[NSData data] forType:NSFilenamesPboardType];
    }
    if (gdk_content_formats_contain_gtype(formats, G_TYPE_STRING) ||
        gdk_content_formats_contain_mime_type(formats, "text/plain") ||
        gdk_content_formats_contain_mime_type(formats, "text/plain;charset=utf-8")) {
        [pb setData:[NSData data] forType:NSPasteboardTypeString];
    }
}

/* What the source of a restricted drag of this process allows within the application, else copy and move */
static NSDragOperation _cr_drop_full_mask(GtkDropTarget *target) {
    if (_cr_drop_is_restricted(target)) {
        GdkDrag *drag = gdk_drop_get_drag(gtk_drop_target_get_current_drop(target));
        NSDragOperation mask = (NSDragOperation)(uintptr_t)g_object_get_data(G_OBJECT(drag), "cr-within-mask");
        if ((mask & NSDragOperationGeneric) && _cr_drop_is_move_key(target)) return NSDragOperationGeneric;
        if (mask != NSDragOperationNone) return mask;
    }
    return NSDragOperationCopy | NSDragOperationMove;
}

/* Whether the last answer of the view of this target was "no operation" (kept with the target: the targets of nested
   views are all asked) */
static void _cr_drop_set_refused(GtkDropTarget *target, BOOL refused) {
    g_object_set_data(G_OBJECT(target), "cr-refused", GINT_TO_POINTER(refused ? 1 : 0));
}

static BOOL _cr_drop_refused(GtkDropTarget *target) {
    return g_object_get_data(G_OBJECT(target), "cr-refused") != NULL;
}

/* The action to answer: what the view said, but a restricted drag offers COPY only and is answered with it (the
   operation the view said is kept for the mask the next calls give, and for the end of the drag) */
static GdkDragAction _cr_drop_answer(GtkDropTarget *target, NSDragOperation op, BOOL copy) {
    g_lastDropOp = op;
    if (_cr_drop_is_restricted(target)) {
        g_lastDropAction = op != NSDragOperationNone ? GDK_ACTION_COPY : (GdkDragAction)0;
    } else {
        g_lastDropAction = (op != NSDragOperationNone && copy) ? GDK_ACTION_COPY : _cr_drag_op_to_gdk(op);
    }
    _cr_drop_set_refused(target, op == NSDragOperationNone);
    return g_lastDropAction;
}

/* A window which a modal session or a sheet of its own blocks takes no drop, as in AppKit (the events the modal
   session blocks do not include those of a drag) */
static BOOL _cr_drop_window_blocked(NSView *view) {
    NSWindow *window = view.window;
    return window && ([window _isBlockedByModal] || window.attachedSheet);
}

/* Asks the view with -draggingUpdated: (the answer is g_lastDropAction then); NO if it has none */
static BOOL _cr_drop_ask_updated(GtkDropTarget *target, NSView *view, double x, double y, BOOL copy) {
    if (![view respondsToSelector:@selector(draggingUpdated:)]) return NO;
    NSDraggingSession *info = [[NSDraggingSession alloc] init];
    info.draggingLocation = [view _windowPointFromGtkX:x y:y];
    info.draggingSourceOperationMask = copy ? NSDragOperationCopy : _cr_drop_full_mask(target);
    _cr_drop_answer(target, [(id<NSDraggingDestination>)view draggingUpdated:(id<NSDraggingInfo>)info], copy);
    return YES;
}

static GdkDragAction _cr_drop_enter_cb(GtkDropTarget *target, double x, double y, gpointer user_data) {
    NSView *view = (__bridge NSView *)user_data;
    if (_cr_drop_window_blocked(view)) return (GdkDragAction)0;
    _cr_drop_declare_external_types(target);
    g_lastDropOp = NSDragOperationNone;
    _cr_drop_set_refused(target, NO);
    BOOL copy = _cr_drop_is_copy(target) || _cr_drop_is_external(target);
    if ([view respondsToSelector:@selector(draggingEntered:)]) {
        NSDraggingSession *info = [[NSDraggingSession alloc] init];
        info.draggingLocation = [view _windowPointFromGtkX:x y:y];
        info.draggingSourceOperationMask = copy ? NSDragOperationCopy : _cr_drop_full_mask(target);
        NSDragOperation op = [(id<NSDraggingDestination>)view draggingEntered:(id<NSDraggingInfo>)info];
        return _cr_drop_answer(target, op, copy);
    }
    /* a view which only has -draggingUpdated: answers with that; one with neither refuses, as NSView's own
       -draggingEntered: does in AppKit */
    return _cr_drop_ask_updated(target, view, x, y, copy) ? g_lastDropAction
                                                         : _cr_drop_answer(target, NSDragOperationNone, copy);
}

static GdkDragAction _cr_drop_motion_cb(GtkDropTarget *target, double x, double y, gpointer user_data) {
    NSView *view = (__bridge NSView *)user_data;
    if (_cr_drop_window_blocked(view)) return (GdkDragAction)0;
    BOOL copy = _cr_drop_is_copy(target) || _cr_drop_is_external(target);
    if (_cr_drop_ask_updated(target, view, x, y, copy)) return g_lastDropAction;
    /* the answer to the entry stays */
    if (_cr_drop_refused(target)) return (GdkDragAction)0;
    return GDK_ACTION_COPY;
}

static void _cr_drop_leave_cb(GtkDropTarget *target, gpointer user_data) {
    (void)target;
    NSView *view = (__bridge NSView *)user_data;
    if ([view respondsToSelector:@selector(draggingExited:)]) {
        NSDraggingSession *info = [[NSDraggingSession alloc] init];
        [(id<NSDraggingDestination>)view draggingExited:(id<NSDraggingInfo>)info];
    }
}

static gboolean _cr_drop_drop_cb(GtkDropTarget *target, const GValue *value, double x, double y, gpointer user_data) {
    NSView *view = (__bridge NSView *)user_data;
    if (_cr_drop_window_blocked(view)) return FALSE;
    /* the last answer of the view was "no operation": no drop, whatever the source makes of the answer */
    if (_cr_drop_refused(target)) {
        _cr_drop_leave_cb(target, user_data); /* (GTK sends no "leave" once it has begun the drop) */
        return FALSE;
    }
    NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    BOOL external = _cr_drop_is_external(target);
    GdkDrop *currentDrop = target ? gtk_drop_target_get_current_drop(target) : NULL;
    BOOL ownDrag = currentDrop && gdk_drop_get_drag(currentDrop); /* the drag has a GdkDrag here: it is this process's */
    if (ownDrag || (value && G_VALUE_HOLDS_STRING(value) && g_strcmp0(g_value_get_string(value), "apekitten-internal-drag") == 0)) {
        /* a drag from this process: its data is already on the drag pasteboard (the value is the marker, or the files and
           the text it offers to other programs: they are no new data) */
    } else if (value && G_VALUE_HOLDS_STRING(value)) {
        const char *str = g_value_get_string(value);
        if (str) {
            [pb clearContents];
            [pb setString:[NSString stringWithUTF8String:str] forType:NSPasteboardTypeString];
        }
    } else if (value && G_VALUE_HOLDS(value, GDK_TYPE_FILE_LIST)) {
        /* the files of another program: all of them (the same as gtk3/CRDnd.m puts there), the paths as the
           archived array NSFilenamesPboardType is and the first URL as public.file-url */
        external = YES;
        GdkFileList *fl = (GdkFileList *)g_value_get_boxed(value);
        GSList *files = fl ? gdk_file_list_get_files(fl) : NULL;
        NSMutableArray<NSString *> *paths = [NSMutableArray array];
        NSString *first = nil;
        for (GSList *l = files; l; l = l->next) {
            char *uri = g_file_get_uri(G_FILE(l->data));
            if (uri) {
                if (!first) first = [NSString stringWithUTF8String:uri];
                g_free(uri);
            }
            char *path = g_file_get_path(G_FILE(l->data));
            if (path) {
                [paths addObject:[NSString stringWithUTF8String:path]];
                g_free(path);
            }
        }
        if (files) g_slist_free(files);
        if (first) {
            [pb clearContents];
            [pb setString:first forType:NSPasteboardTypeFileURL];
            if (paths.count > 0) {
                [pb setData:[NSKeyedArchiver archivedDataWithRootObject:paths] forType:NSFilenamesPboardType];
            }
        }
    }
    if ([view respondsToSelector:@selector(performDragOperation:)]) {
        NSDraggingSession *info = [[NSDraggingSession alloc] init];
        info.draggingLocation = [view _windowPointFromGtkX:x y:y];
        /* copy when Ctrl/Alt or GDK_ACTION_COPY is active on the drop, and always for a drag of another program;
           else move */
        BOOL isCopy = external || _cr_drop_is_copy(target) ||
                      (!_cr_drop_is_restricted(target) && g_lastDropAction == GDK_ACTION_COPY);
        NSDragOperation dropMask = isCopy ? NSDragOperationCopy : NSDragOperationMove;
        if (!isCopy && !external && _cr_drop_is_restricted(target) && _cr_drop_full_mask(target) == NSDragOperationGeneric) {
            dropMask = NSDragOperationGeneric; /* Shift or Command held */
        }
        info.draggingSourceOperationMask = dropMask;
        if (ownDrag) g_inProcessDropOp = dropMask;
        id<NSDraggingDestination> dest = (id<NSDraggingDestination>)view;
        id<NSDraggingInfo> sender = (id<NSDraggingInfo>)info;
        /* the sequence of AppKit: prepare, perform, conclude (the first and the last are optional) */
        BOOL ok = ![view respondsToSelector:@selector(prepareForDragOperation:)] || [dest prepareForDragOperation:sender];
        ok = ok && [dest performDragOperation:sender];
        if (ok && [view respondsToSelector:@selector(concludeDragOperation:)]) [dest concludeDragOperation:sender];
        /* the drag is over for the destination, whatever came of it */
        if ([view respondsToSelector:@selector(draggingEnded:)]) [dest draggingEnded:sender];
        return ok ? TRUE : FALSE;
    }
    return FALSE;
}

/* Nothing to do: the drop target of a GtkText takes only what its text can take, else GTK 4 asks the widgets around it */
void _cr_dnd_install_entry(GtkWidget *entry) {
    (void)entry;
}

/* The drop target of a view's widget is kept as data of the widget */
void _crb_view_register_drag_types(CRViewPeer peer, void *view, NSArray *types) {
    /* a drag of files usually offers its paths as text too: the view which asked for files gets the files */
    BOOL wantsFiles = [types containsObject:NSPasteboardTypeFileURL] ||
                      [types containsObject:NSFilenamesPboardType];
    GType gtypes[2] = { wantsFiles ? GDK_TYPE_FILE_LIST : G_TYPE_STRING, wantsFiles ? G_TYPE_STRING : GDK_TYPE_FILE_LIST };
    GtkDropTarget *dt = gtk_drop_target_new(G_TYPE_INVALID,
                                            (GdkDragAction)(GDK_ACTION_COPY | GDK_ACTION_MOVE));
    gtk_drop_target_set_gtypes(dt, gtypes, 2);
    g_signal_connect(dt, "enter", G_CALLBACK(_cr_drop_enter_cb), view);
    g_signal_connect(dt, "motion", G_CALLBACK(_cr_drop_motion_cb), view);
    g_signal_connect(dt, "leave", G_CALLBACK(_cr_drop_leave_cb), view);
    g_signal_connect(dt, "drop", G_CALLBACK(_cr_drop_drop_cb), view);
    gtk_widget_add_controller((GtkWidget *)peer, GTK_EVENT_CONTROLLER(dt));
    g_object_set_data(G_OBJECT(peer), "cr-drop-target", dt);
}

void _crb_view_unregister_drag_types(CRViewPeer peer) {
    GtkDropTarget *dt = (GtkDropTarget *)g_object_get_data(G_OBJECT(peer), "cr-drop-target");
    if (dt) {
        gtk_widget_remove_controller((GtkWidget *)peer, GTK_EVENT_CONTROLLER(dt));
        g_object_set_data(G_OBJECT(peer), "cr-drop-target", NULL);
    }
}

/* What a drag started by this process carries on the GDK side: a marker only. The data is on the drag
   pasteboard, which the drop target of the same process reads. */
static NSString *const _cr_internal_drag_marker = @"apekitten-internal-drag";

/* What a drag offers (GTK 4). The items stay on the drag pasteboard for a destination of this process. Other programs
   are offered what the pasteboard writers of the items carry: their file URLs as a GdkFileList (the text/uri-list and
   the portal formats follow from it) when the source allows copying outside of the application, and their text as a
   string; with neither, a marker string. A drag with file URLs offers COPY and nothing else, to every destination, as
   a file manager must never move the files of the user and GTK cannot restrict the action for one destination; the
   drop of this process then gets the source's own mask (restricted, see _cr_drop_is_restricted). A drag with text only
   offers what the source allows outside of the application. *actions: what the GdkDrag offers, *within: what the
   source allows within the application, *restricted: the actions are not those of *within. */
GdkContentProvider *_CRDragContentProvider(NSArray<NSDraggingItem *> *items, id source, NSDraggingSession *session,
                                           GdkDragAction *actions, NSDragOperation *within, BOOL *restricted) {
    NSDragOperation mask = _CRDragSourceMask(source, session, NSDraggingContextWithinApplication);
    NSDragOperation outside = _CRDragSourceMask(source, session, NSDraggingContextOutsideApplication);
    GdkDragAction inside = (GdkDragAction)0;
    if (mask & NSDragOperationCopy) inside = (GdkDragAction)(inside | GDK_ACTION_COPY);
    if (mask & (NSDragOperationMove | NSDragOperationGeneric)) inside = (GdkDragAction)(inside | GDK_ACTION_MOVE);
    if (!inside) inside = GDK_ACTION_COPY;

    NSArray<NSString *> *uris = nil;
    NSString *text = nil;
    _CRDragOutboundData(items, &uris, &text);
    if (!(outside & NSDragOperationCopy)) uris = nil;
    GdkDragAction outsideActions = (GdkDragAction)0;
    if (outside & NSDragOperationCopy) outsideActions = (GdkDragAction)(outsideActions | GDK_ACTION_COPY);
    if (outside & (NSDragOperationMove | NSDragOperationGeneric)) outsideActions = (GdkDragAction)(outsideActions | GDK_ACTION_MOVE);
    if (!outsideActions) text = nil;

    GdkDragAction offered = inside;
    GPtrArray *parts = g_ptr_array_new();
    if (uris.count > 0) {
        GFile **files = g_new0(GFile *, uris.count);
        for (NSUInteger i = 0; i < uris.count; i++) files[i] = g_file_new_for_uri([uris[i] UTF8String]);
        GdkFileList *list = gdk_file_list_new_from_array(files, uris.count);
        for (NSUInteger i = 0; i < uris.count; i++) g_object_unref(files[i]);
        g_free(files);
        g_ptr_array_add(parts, gdk_content_provider_new_typed(GDK_TYPE_FILE_LIST, list));
        g_boxed_free(GDK_TYPE_FILE_LIST, list);
        offered = GDK_ACTION_COPY;
    } else if (text) {
        offered = outsideActions;
    }
    if (text) g_ptr_array_add(parts, gdk_content_provider_new_typed(G_TYPE_STRING, [text UTF8String]));
    if (parts->len == 0) g_ptr_array_add(parts, gdk_content_provider_new_typed(G_TYPE_STRING, [_cr_internal_drag_marker UTF8String]));
    GdkContentProvider *content;
    if (parts->len == 1) {
        content = g_ptr_array_index(parts, 0);
    } else {
        content = gdk_content_provider_new_union((GdkContentProvider **)parts->pdata, parts->len); /* takes the parts */
    }
    g_ptr_array_free(parts, TRUE);
    *actions = offered;
    *within = mask;
    *restricted = offered != inside;
    return content;
}

static gboolean _cr_drag_unref_idle(gpointer drag) {
    g_object_unref(drag);
    return G_SOURCE_REMOVE;
}

/* `end` is a dictionary: session, source, done. The GdkDrag reference is released once the drag is over. */
static void _cr_drag_end(GdkDrag *drag, NSMutableDictionary *end, NSDragOperation op) {
    if ([end[@"done"] boolValue]) return;
    end[@"done"] = @YES;
    id source = end[@"source"];
    if ([source respondsToSelector:@selector(draggingSession:endedAtPoint:operation:)]) {
        [source draggingSession:end[@"session"] endedAtPoint:NSZeroPoint operation:op];
    }
    g_idle_add(_cr_drag_unref_idle, drag);
}

/* The drop was performed: the operation the drop was made with. A drop in this process is what its view did; another
   program's is the action it selected (copy for a drag which carries files). */
static void _cr_drag_finished_cb(GdkDrag *drag, gpointer ud) {
    NSDragOperation op = g_inProcessDropOp;
    if (op == NSDragOperationNone) {
        GdkDragAction a = gdk_drag_get_selected_action(drag);
        op = (a & GDK_ACTION_MOVE) ? NSDragOperationMove : (a & GDK_ACTION_COPY) ? NSDragOperationCopy :
             (a & GDK_ACTION_LINK) ? NSDragOperationLink : NSDragOperationMove;
    }
    g_inProcessDropOp = NSDragOperationNone;
    _cr_drag_end(drag, (__bridge NSMutableDictionary *)ud, op);
}

static void _cr_drag_cancel_cb(GdkDrag *drag, GdkDragCancelReason reason, gpointer ud) {
    (void)reason;
    _cr_drag_end(drag, (__bridge NSMutableDictionary *)ud, NSDragOperationNone);
}

static void _cr_release_object_ptr(void *p) { if (p) (void)CFBridgingRelease(p); }

/* The picture of the items as the icon of the drag: a texture of the size in points, the pointer at the point of the
   picture which was pressed */
static void _cr_drag_set_icon(GdkDrag *drag, NSView *view, NSArray<NSDraggingItem *> *items, NSEvent *event) {
    double ptW = 0, ptH = 0, hotX = 0, hotY = 0;
    cairo_surface_t *picture = _cr_dnd_picture(view, items, event, &ptW, &ptH, &hotX, &hotY);
    if (!picture) return;
    int iw = cairo_image_surface_get_width(picture), ih = cairo_image_surface_get_height(picture);
    int w = MAX(1, (int)lround(ptW)), h = MAX(1, (int)lround(ptH));
    cairo_surface_t *copy = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, w, h);
    cairo_t *cr = cairo_create(copy);
    cairo_scale(cr, (double)w / iw, (double)h / ih);
    cairo_set_source_surface(cr, picture, 0, 0);
    cairo_paint(cr);
    cairo_destroy(cr);
    cairo_surface_flush(copy);
    int stride = cairo_image_surface_get_stride(copy);
    GBytes *bytes = g_bytes_new(cairo_image_surface_get_data(copy), (gsize)stride * (gsize)h);
    GdkTexture *texture = gdk_memory_texture_new(w, h, GDK_MEMORY_B8G8R8A8_PREMULTIPLIED, bytes, (gsize)stride);
    gtk_drag_icon_set_from_paintable(drag, GDK_PAINTABLE(texture), (int)lround(hotX * w / iw), (int)lround(hotY * h / ih));
    g_object_unref(texture);
    g_bytes_unref(bytes);
    cairo_surface_destroy(copy);
}

void _crb_view_begin_drag(NSView *view, NSDraggingSession *session, NSArray<NSDraggingItem *> *items, NSEvent *event,
                          id source) {
    GtkWidget *widget = view->_peer;
    if (!widget) return;
    GtkNative *native = gtk_widget_get_native(widget);
    GdkSurface *surface = native ? gtk_native_get_surface(native) : NULL;
    if (!surface) return;
    GdkDisplay *display = gdk_surface_get_display(surface);
    GdkSeat *seat = display ? gdk_display_get_default_seat(display) : NULL;
    GdkDevice *device = seat ? gdk_seat_get_pointer(seat) : NULL;
    if (!device) return;

    GdkDragAction actions = (GdkDragAction)0;
    NSDragOperation within = NSDragOperationNone;
    BOOL restricted = NO;
    GdkContentProvider *content = _CRDragContentProvider(items, source, session, &actions, &within, &restricted);
    g_lastDropOp = NSDragOperationNone;
    g_inProcessDropOp = NSDragOperationNone;
    GdkDrag *drag = gdk_drag_begin(surface, device, content, actions, 0, 0);
    g_object_unref(content);
    if (!drag) return;
    _cr_drag_set_icon(drag, view, items, event);
    if (restricted) {
        g_object_set_data(G_OBJECT(drag), "cr-restricted", GINT_TO_POINTER(1));
        g_object_set_data(G_OBJECT(drag), "cr-within-mask", (gpointer)(uintptr_t)within);
    }

    NSMutableDictionary *end = [NSMutableDictionary dictionary];
    end[@"session"] = session;
    if (source) end[@"source"] = source;
    g_object_set_data_full(G_OBJECT(drag), "cr-drag-end", (void *)CFBridgingRetain(end), (GDestroyNotify)_cr_release_object_ptr);
    g_signal_connect(drag, "dnd-finished", G_CALLBACK(_cr_drag_finished_cb), (__bridge void *)end);
    g_signal_connect(drag, "cancel", G_CALLBACK(_cr_drag_cancel_cb), (__bridge void *)end);
    /* the reference from gdk_drag_begin is kept until the drag ends (_cr_drag_end) */
}
