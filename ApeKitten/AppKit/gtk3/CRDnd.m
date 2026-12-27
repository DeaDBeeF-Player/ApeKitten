/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * CRDnd.m (GTK 3): drag and drop. The GTK 4 counterpart is gtk4/CRViewDnd.m.
 *
 * Destination. A GTK 3 view widget has no GdkWindow, so it cannot be a drop site: every
 * NSWindow's toplevel is one instead (gtk_drag_dest_set with motion tracking, installed with the input router), and
 * the views are found the way the router finds them for a click: the view under the pointer (-hitTest:), then its
 * superviews, until one has registered dragged types which the drag offers. A native widget which is a drop site
 * itself (a text entry) is asked by GTK first, as the widgets below the toplevel always are; it leaves the drag to the
 * views unless its text can take it (_cr_dnd_install_entry). The GTK signals become the
 * NSDraggingDestination calls of AppKit:
 *   drag-motion   draggingEntered: when the view under the pointer is another one (draggingExited: for the old one),
 *                 draggingUpdated: otherwise; the operation it returns is the gdk_drag_status;
 *   drag-leave    draggingExited:, but GTK sends it before drag-drop too, so it waits for the main loop: a drop which
 *                 follows takes the pending exit back. On Wayland a second one comes after drag-drop, because the
 *                 compositor ends every drop with a leave: it says nothing, the drop has the view until its data comes;
 *   drag-drop     asks for the data (gtk_drag_get_data), which arrives, from another program some turns of the main loop
 *                 later, in
 *   drag-data-received   the drag pasteboard is filled (files and text of other programs), then
 *                 prepareForDragOperation:, performDragOperation:, concludeDragOperation:, gtk_drag_finish. Data which
 *                 can't be read is draggingExited: and gtk_drag_finish, and so is a new drag before the data.
 * The draggingInfo is an NSDraggingSession (as on GTK 4): the location in window coordinates, the pasteboard, the
 * source operation mask (copy when Control or Alt is held or the destination last answered copy, the generic operation
 * alone when Shift or Command is held, else what the drag offers) and the source object of a drag of this process.
 *
 * Source. -beginDraggingSessionWithItems:event:source: starts gtk_drag_begin_with_coordinates on the toplevel from the
 * motion event the router is handling. The items stay on the drag pasteboard, which a destination of the same
 * process reads (the marker target). Other programs are offered what the pasteboard writers of the items carry: the
 * file URLs as text/uri-list and the text as text/plain, UTF8_STRING (drag-data-get). GTK cannot restrict the action
 * for one destination, so a drag which carries file URLs offers COPY and nothing else, to every destination: a file
 * manager must never MOVE the files of the user (drag-data-delete is not answered either). A list whose rows are
 * dragged within it can still move them: a destination of this process gets the operations the source allows within the
 * application (COPY, MOVE, Generic: draggingSourceOperationMask) and what the view answered is what the source's drag
 * end reports, though GTK has COPY as the action of the drop. Not offered at all when the source allows no copying
 * outside of the application. The icon is the image of the first dragging item. drag-failed is a cancel (Escape, a drop
 * on nothing), drag-end gives draggingSession:endedAtPoint:operation: (copy for a drop in another program, none for a
 * cancel).
 * GTK takes the pointer for the drag and never reports the release of the button: the router forgets the press when
 * the drag starts, and the view gets no mouseUp, as in AppKit.
 */
#import <AppKit/AppKit.h>
#import "../gtk/_cr_internal_gtk.h"

static NSString *const kInternalTarget = @"application/x-apekitten-drag";
static NSString *const kInternalMarker = @"apekitten-internal-drag";

/* A drag of this process: its session and source, until the drag ends */
@interface _CRDndSource : NSObject {
@public
    NSDraggingSession *session;
    id source;
    GtkWidget *toplevel;
    GdkDragContext *context;
    gulong dataGetId, endId, failedId;
    BOOL failed;
    NSArray<NSString *> *uris;    /* offered as text/uri-list */
    NSString *text;               /* offered as text */
    BOOL copyOnly;                /* the drag offers less than the source allows within the application (COPY only, for the
                                     file URLs it carries): destinations of this process get withinMask, not the action */
    NSDragOperation withinMask;   /* what the source allows within the application */
    NSDragOperation internalOp;   /* what a view of this process answered to the drop, None while there was none */
}
@end
@implementation _CRDndSource
@end

static _CRDndSource *g_dragSource;

/* The state of the drop site of one toplevel */
@interface _CRDndSite : NSObject {
@public
    __weak NSWindow *window;
    GtkWidget *toplevel;
    GdkDragContext *context;      /* the drag being tracked (compared, not owned) */
    NSView *target;               /* the view which has had draggingEntered: */
    NSDraggingSession *info;
    GdkDragAction lastAction;     /* what the last status said */
    NSDragOperation lastOp;       /* what the view answered the last time (the status is within what GTK offers) */
    BOOL internal;                /* the drag is one of this process */
    guint leaveIdle;              /* a draggingExited: which waits for the main loop */
    BOOL dropping;                /* the data of a drop was asked for */
    GdkDragContext *dropContext;  /* the drag of that drop (owned), until gtk_drag_finish */
    NSView *dropView;
    NSPoint dropPoint;
    guint dropTime;
}
@end
@implementation _CRDndSite
- (void)dealloc {
    if (leaveIdle) g_source_remove(leaveIdle);
    if (dropContext) { /* the window went away before the data came */
        gtk_drag_finish(dropContext, FALSE, FALSE, dropTime);
        g_object_unref(dropContext);
    }
}
@end

static void _cr_dnd_release_cb(gpointer data) {
    (void)CFBridgingRelease(data);
}

static _CRDndSite *_cr_dnd_site_of(gpointer data) {
    NSWindow *win = (__bridge NSWindow *)data;
    GtkWidget *tl = win ? [win _gtkWindowWidget] : NULL;
    return tl ? (__bridge _CRDndSite *)g_object_get_data(G_OBJECT(tl), "cr-dnd-site") : nil;
}

/* --- Operations and actions --- */

static NSDragOperation _cr_dnd_ops_from_actions(GdkDragAction actions) {
    NSDragOperation ops = NSDragOperationNone;
    if (actions & GDK_ACTION_COPY) ops |= NSDragOperationCopy;
    if (actions & GDK_ACTION_MOVE) ops |= NSDragOperationMove | NSDragOperationGeneric;
    if (actions & GDK_ACTION_LINK) ops |= NSDragOperationLink;
    return ops;
}

static GdkDragAction _cr_dnd_actions_from_ops(NSDragOperation op) {
    GdkDragAction a = (GdkDragAction)0;
    if (op & NSDragOperationCopy) a = (GdkDragAction)(a | GDK_ACTION_COPY);
    if (op & (NSDragOperationMove | NSDragOperationGeneric)) a = (GdkDragAction)(a | GDK_ACTION_MOVE);
    if (op & NSDragOperationLink) a = (GdkDragAction)(a | GDK_ACTION_LINK);
    return a;
}

/* The one action to answer with for the operation a view returned, one the source offers */
static GdkDragAction _cr_dnd_pick_action(NSDragOperation op, GdkDragAction offered, BOOL internal) {
    if (op == NSDragOperationNone) return (GdkDragAction)0;
    GdkDragAction want = (op & (NSDragOperationMove | NSDragOperationGeneric)) ? GDK_ACTION_MOVE :
                         (op & NSDragOperationCopy) ? GDK_ACTION_COPY :
                         (op & NSDragOperationLink) ? GDK_ACTION_LINK : GDK_ACTION_COPY;
    /* a drag of another program is never answered with a move when it can be a copy: the program would delete
       what the user dragged out of it */
    if (!internal && want == GDK_ACTION_MOVE && (offered & GDK_ACTION_COPY)) want = GDK_ACTION_COPY;
    if (offered & want) return want;
    if (offered & GDK_ACTION_COPY) return GDK_ACTION_COPY;
    if (offered & GDK_ACTION_MOVE) return GDK_ACTION_MOVE;
    if (offered & GDK_ACTION_LINK) return GDK_ACTION_LINK;
    return (GdkDragAction)0;
}

/* --- The drag pasteboard of another program's drag --- */

static BOOL _cr_dnd_is_text_target(NSString *name) {
    return [name isEqualToString:@"UTF8_STRING"] || [name isEqualToString:@"STRING"] || [name isEqualToString:@"TEXT"] ||
           [name isEqualToString:@"COMPOUND_TEXT"] || [name hasPrefix:@"text/plain"];
}

/* Before the data is there the pasteboard names its types, with no data (what the views ask about when they decide) */
static void _cr_dnd_declare_external_types(GdkDragContext *ctx) {
    NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    [pb clearContents];
    for (GList *l = gdk_drag_context_list_targets(ctx); l; l = l->next) {
        char *name = gdk_atom_name(GDK_POINTER_TO_ATOM(l->data));
        if (!name) continue;
        NSString *n = [NSString stringWithUTF8String:name];
        g_free(name);
        if ([n isEqualToString:@"text/uri-list"]) {
            [pb setData:[NSData data] forType:NSPasteboardTypeFileURL];
            [pb setData:[NSData data] forType:NSFilenamesPboardType];
        } else if (_cr_dnd_is_text_target(n)) {
            [pb setData:[NSData data] forType:NSPasteboardTypeString];
        }
    }
}

/* The data of a drop of another program, put on the drag pasteboard */
static BOOL _cr_dnd_fill_external(GtkSelectionData *sel) {
    NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    if (gtk_selection_data_get_length(sel) < 0) return NO;
    char *tname = gdk_atom_name(gtk_selection_data_get_target(sel));
    NSString *target = tname ? [NSString stringWithUTF8String:tname] : @"";
    g_free(tname);
    if ([target isEqualToString:@"text/uri-list"]) {
        gchar **uris = gtk_selection_data_get_uris(sel);
        if (!uris) return NO;
        NSMutableArray<NSString *> *paths = [NSMutableArray array];
        NSString *first = nil;
        for (int i = 0; uris[i]; i++) {
            if (!first) first = [NSString stringWithUTF8String:uris[i]];
            char *path = g_filename_from_uri(uris[i], NULL, NULL);
            if (path) {
                [paths addObject:[NSString stringWithUTF8String:path]];
                g_free(path);
            }
        }
        g_strfreev(uris);
        if (!first) return NO;
        [pb clearContents];
        [pb setString:first forType:NSPasteboardTypeFileURL];
        if (paths.count > 0) {
            [pb setData:[NSKeyedArchiver archivedDataWithRootObject:paths] forType:NSFilenamesPboardType];
        }
        return YES;
    }
    guchar *text = gtk_selection_data_get_text(sel);
    if (!text) return NO;
    [pb clearContents];
    [pb setString:[NSString stringWithUTF8String:(const char *)text] forType:NSPasteboardTypeString];
    g_free(text);
    return YES;
}

/* --- Finding the view --- */

static BOOL _cr_dnd_view_accepts(NSView *v, NSPasteboard *pb) {
    NSArray<NSPasteboardType> *registered = v->_registeredDraggedTypes;
    if (registered.count == 0) return NO;
    if (![v respondsToSelector:@selector(draggingEntered:)] && ![v respondsToSelector:@selector(draggingUpdated:)] &&
        ![v respondsToSelector:@selector(performDragOperation:)]) return NO;
    NSArray *types = pb.types;
    for (NSPasteboardType t in registered) {
        if ([types containsObject:t]) return YES;
    }
    return NO;
}

/* The view which takes a drop at a point of the toplevel: the view under it or the nearest superview which registered
   for a type of the drag */
static NSView *_cr_dnd_view_at(_CRDndSite *site, double x, double y) {
    NSPasteboard *pb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    for (NSView *v = _cr_input_view_at(site->toplevel, x, y); v; v = v->_superview) {
        if (_cr_dnd_view_accepts(v, pb)) return v;
    }
    return nil;
}

/* --- The draggingInfo --- */

static NSDraggingSession *_cr_dnd_info(_CRDndSite *site, double x, double y, GdkDragContext *ctx) {
    NSDraggingSession *info = site->info;
    info.draggingLocation = _cr_input_window_point(site->toplevel, x, y);
    GdkDragAction offered = gdk_drag_context_get_actions(ctx);
    BOOL copy = (NSEvent.modifierFlags & (NSEventModifierFlagControl | NSEventModifierFlagOption)) != 0 ||
                site->lastAction == GDK_ACTION_COPY;
    NSDragOperation ops = _cr_dnd_ops_from_actions(offered);
    if (site->internal && g_dragSource && g_dragSource->copyOnly) {
        /* GTK offers COPY only (the drag carries files for other programs), so the action says nothing: the source's
           own mask is what the views get, and it is a copy when a view answered that and nothing else */
        ops = g_dragSource->withinMask ? g_dragSource->withinMask : (NSDragOperationCopy | NSDragOperationMove);
        NSEventModifierFlags held = NSEvent.modifierFlags;
        BOOL copyKey = (held & (NSEventModifierFlagControl | NSEventModifierFlagOption)) != 0;
        /* Shift (the GTK and Windows convention) or Command (as on macOS) leaves the generic operation of the
           source's mask only: what a view which copies by default takes for a move */
        BOOL moveKey = !copyKey && (held & (NSEventModifierFlagShift | NSEventModifierFlagCommand)) != 0;
        if (moveKey && (ops & NSDragOperationGeneric)) ops = NSDragOperationGeneric;
        copy = copyKey || (!moveKey && site->lastOp != NSDragOperationNone &&
                           !(site->lastOp & (NSDragOperationMove | NSDragOperationGeneric)));
        offered = (GdkDragAction)(offered | GDK_ACTION_COPY);
    }
    if (!site->internal && (offered & GDK_ACTION_COPY)) ops = NSDragOperationCopy; /* what a file manager offers */
    info.draggingSourceOperationMask = (copy && (offered & GDK_ACTION_COPY)) ? NSDragOperationCopy
                                       : (ops != NSDragOperationNone ? ops : (NSDragOperationCopy | NSDragOperationMove));
    info.draggingSource = (site->internal && g_dragSource) ? g_dragSource->source : nil;
    return info;
}

static void _cr_dnd_send_exited(_CRDndSite *site) {
    NSView *v = site->target;
    site->target = nil;
    site->lastAction = (GdkDragAction)0;
    site->lastOp = NSDragOperationNone;
    if (v && [v respondsToSelector:@selector(draggingExited:)]) {
        [(id<NSDraggingDestination>)v draggingExited:(id<NSDraggingInfo>)site->info];
    }
}

static void _cr_dnd_begin_tracking(_CRDndSite *site, GdkDragContext *ctx) {
    site->context = ctx;
    site->internal = g_dragSource && g_dragSource->context && gtk_drag_get_source_widget(ctx) == g_dragSource->toplevel;
    site->lastAction = (GdkDragAction)0;
    site->lastOp = NSDragOperationNone;
    site->info = [[NSDraggingSession alloc] init];
    if (!site->internal) _cr_dnd_declare_external_types(ctx);
}

/* Another drag has begun while the data of a drop was awaited: that drop is over, for the view and for the source. On
   Wayland all drags have the same context, and to finish it would end the new drag; the compositor has told the source of
   the old one. */
static void _cr_dnd_abandon_drop(_CRDndSite *site, GdkDragContext *next) {
    if (!site->dropping) return;
    GdkDragContext *ctx = site->dropContext;
    site->dropContext = NULL;
    site->dropping = NO;
    site->dropView = nil;
    site->context = NULL;
    _cr_dnd_send_exited(site);
    if (ctx != next) gtk_drag_finish(ctx, FALSE, FALSE, site->dropTime);
    g_object_unref(ctx);
}

/* --- Destination signals --- */

/* A window which a modal session or a sheet of its own blocks takes no drop, as in AppKit (the pointer events GTK 3
   blocks do not include those of a drag) */
static BOOL _cr_dnd_window_blocked(_CRDndSite *site) {
    NSWindow *window = site->window;
    return window && ([window _isBlockedByModal] || window.attachedSheet);
}

static gboolean _cr_dnd_motion_cb(GtkWidget *widget, GdkDragContext *ctx, gint x, gint y, guint time, gpointer data) {
    (void)widget;
    _CRDndSite *site = _cr_dnd_site_of(data);
    if (!site) return FALSE;
    _cr_dnd_abandon_drop(site, ctx);
    if (_cr_dnd_window_blocked(site)) {
        if (site->leaveIdle) {
            g_source_remove(site->leaveIdle);
            site->leaveIdle = 0;
        }
        _cr_dnd_send_exited(site);
        gdk_drag_status(ctx, (GdkDragAction)0, time);
        return FALSE;
    }
    if (site->leaveIdle) { /* it left and came back: the exit is due now */
        g_source_remove(site->leaveIdle);
        site->leaveIdle = 0;
        _cr_dnd_send_exited(site);
    }
    if (site->context != ctx) _cr_dnd_begin_tracking(site, ctx);

    NSView *view = _cr_dnd_view_at(site, x, y);
    NSDragOperation op = NSDragOperationNone;
    if (view != site->target) {
        _cr_dnd_send_exited(site);
        if (view) {
            site->target = view;
            if ([view respondsToSelector:@selector(draggingEntered:)]) {
                op = [(id<NSDraggingDestination>)view draggingEntered:(id<NSDraggingInfo>)_cr_dnd_info(site, x, y, ctx)];
            }
            /* AppKit sends draggingUpdated: after the entry as well: a view which only implements it still answers */
            if (op == NSDragOperationNone && ![view respondsToSelector:@selector(draggingEntered:)] &&
                [view respondsToSelector:@selector(draggingUpdated:)]) {
                op = [(id<NSDraggingDestination>)view draggingUpdated:(id<NSDraggingInfo>)_cr_dnd_info(site, x, y, ctx)];
            }
        }
    } else if (view) {
        if ([view respondsToSelector:@selector(draggingUpdated:)]) {
            op = [(id<NSDraggingDestination>)view draggingUpdated:(id<NSDraggingInfo>)_cr_dnd_info(site, x, y, ctx)];
        } else {
            /* the answer to the entry stays, a refusal too; a view without -draggingEntered: refuses, as NSView's own
               does in AppKit */
            op = site->lastOp;
        }
    }
    GdkDragAction offeredActions = gdk_drag_context_get_actions(ctx);
    /* GTK limits what a drag offers to the action of the modifier held (Shift: MOVE only), so a drag which offers COPY
       only has nothing at all with Shift: the destination of this process still takes it as the copy it is for GTK,
       the operation (generic) is what the views and the source see */
    if (site->internal && g_dragSource && g_dragSource->copyOnly) offeredActions = (GdkDragAction)(offeredActions | GDK_ACTION_COPY);
    GdkDragAction action = view ? _cr_dnd_pick_action(op, offeredActions, site->internal) : (GdkDragAction)0;
    site->lastAction = action;
    site->lastOp = view ? op : NSDragOperationNone;
    gdk_drag_status(ctx, action, time);
    /* TRUE for a view which refuses the drag as well (the status says so): GTK sends drag-leave only to a widget which
       has answered TRUE, and the view has had draggingEntered:, so it must get draggingExited: */
    return view != nil;
}

static gboolean _cr_dnd_leave_idle_cb(gpointer data) {
    _CRDndSite *site = (__bridge _CRDndSite *)data;
    site->leaveIdle = 0;
    _cr_dnd_send_exited(site);
    site->context = NULL;
    return G_SOURCE_REMOVE;
}

static void _cr_dnd_leave_cb(GtkWidget *widget, GdkDragContext *ctx, guint time, gpointer data) {
    (void)widget; (void)ctx; (void)time;
    _CRDndSite *site = _cr_dnd_site_of(data);
    if (!site || site->leaveIdle || !site->target) return;
    if (site->dropping) return; /* the leave which follows a drop on Wayland: the data is still to come */
    /* a drop comes after this signal: wait to see whether it does */
    site->leaveIdle = g_idle_add(_cr_dnd_leave_idle_cb, (__bridge void *)site);
}

static void _cr_dnd_finish(_CRDndSite *site, GdkDragContext *ctx, BOOL ok, guint time) {
    GdkDragContext *owned = site->dropContext;
    site->dropContext = NULL;
    site->dropping = NO;
    site->dropView = nil;
    site->target = nil;
    site->context = NULL;
    site->lastAction = (GdkDragAction)0;
    gtk_drag_finish(ctx, ok ? TRUE : FALSE, FALSE, time);
    if (owned) g_object_unref(owned);
}

static gboolean _cr_dnd_drop_cb(GtkWidget *widget, GdkDragContext *ctx, gint x, gint y, guint time, gpointer data) {
    _CRDndSite *site = _cr_dnd_site_of(data);
    if (!site) return FALSE;
    _cr_dnd_abandon_drop(site, ctx);
    if (site->leaveIdle) {
        g_source_remove(site->leaveIdle);
        site->leaveIdle = 0;
    }
    if (site->context != ctx) _cr_dnd_begin_tracking(site, ctx);
    if (_cr_dnd_window_blocked(site)) {
        _cr_dnd_send_exited(site);
        _cr_dnd_finish(site, ctx, NO, time);
        return TRUE;
    }
    if (site->target && site->lastOp == NSDragOperationNone) {
        /* the last answer of the view was "no operation": a source which drops all the same (it had not seen the answer
           yet, or does not care) gets no drop */
        _cr_dnd_send_exited(site);
        _cr_dnd_finish(site, ctx, NO, time);
        return TRUE;
    }
    NSView *view = site->target ?: _cr_dnd_view_at(site, x, y);
    if (!view) {
        _cr_dnd_finish(site, ctx, NO, time);
        return TRUE;
    }
    GdkAtom target = GDK_NONE;
    if (site->internal) {
        target = gdk_atom_intern(kInternalTarget.UTF8String, FALSE);
    } else {
        /* the kind of data the view registered for: files first, then text, else what GTK finds */
        NSArray<NSPasteboardType> *reg = view->_registeredDraggedTypes;
        BOOL wantFiles = [reg containsObject:NSPasteboardTypeFileURL] || [reg containsObject:NSFilenamesPboardType];
        BOOL wantText = [reg containsObject:NSPasteboardTypeString];
        for (GList *l = gdk_drag_context_list_targets(ctx); l && target == GDK_NONE; l = l->next) {
            char *name = gdk_atom_name(GDK_POINTER_TO_ATOM(l->data));
            NSString *n = name ? [NSString stringWithUTF8String:name] : @"";
            g_free(name);
            if (wantFiles && [n isEqualToString:@"text/uri-list"]) target = GDK_POINTER_TO_ATOM(l->data);
        }
        for (GList *l = gdk_drag_context_list_targets(ctx); l && target == GDK_NONE && wantText; l = l->next) {
            char *name = gdk_atom_name(GDK_POINTER_TO_ATOM(l->data));
            NSString *n = name ? [NSString stringWithUTF8String:name] : @"";
            g_free(name);
            if (_cr_dnd_is_text_target(n)) target = GDK_POINTER_TO_ATOM(l->data);
        }
        if (target == GDK_NONE) target = gtk_drag_dest_find_target(widget, ctx, NULL);
    }
    if (target == GDK_NONE) {
        _cr_dnd_send_exited(site);
        _cr_dnd_finish(site, ctx, NO, time);
        return TRUE;
    }
    /* GTK gives the data (or that there is none) only for a target of the widget's list, which hasn't all names of text */
    GtkTargetList *list = gtk_drag_dest_get_target_list(widget);
    if (list && !gtk_target_list_find(list, target, NULL)) gtk_target_list_add(list, target, 0, 3);
    site->dropping = YES;
    site->dropContext = g_object_ref(ctx);
    site->dropView = view;
    site->dropPoint = _cr_input_window_point(site->toplevel, x, y);
    site->dropTime = time;
    site->target = view;
    site->info.draggingLocation = site->dropPoint;
    gtk_drag_get_data(widget, ctx, target, time);
    return TRUE;
}

static void _cr_dnd_data_received_cb(GtkWidget *widget, GdkDragContext *ctx, gint x, gint y, GtkSelectionData *sel,
                                     guint info, guint time, gpointer data) {
    (void)widget; (void)info;
    _CRDndSite *site = _cr_dnd_site_of(data);
    if (!site || !site->dropping || site->dropContext != ctx) return;
    NSView *view = site->dropView;
    BOOL ok = NO;
    BOOL have = site->internal ? YES : _cr_dnd_fill_external(sel);
    if (have && view) {
        NSDraggingSession *info2 = _cr_dnd_info(site, x, y, ctx);
        info2.draggingLocation = site->dropPoint;
        id<NSDraggingInfo> sender = (id<NSDraggingInfo>)info2;
        id<NSDraggingDestination> dest = (id<NSDraggingDestination>)view;
        BOOL go = YES;
        /* the view has the drop now, whatever GTK sends if it runs the main loop (an alert) */
        site->dropping = NO;
        site->target = nil;
        if ([view respondsToSelector:@selector(prepareForDragOperation:)]) {
            go = [dest prepareForDragOperation:sender];
        }
        if (go && [view respondsToSelector:@selector(performDragOperation:)]) {
            ok = [dest performDragOperation:sender];
        }
        if (ok && [view respondsToSelector:@selector(concludeDragOperation:)]) {
            [dest concludeDragOperation:sender];
        }
        /* the drag is over for the destination, whatever came of it */
        if ([view respondsToSelector:@selector(draggingEnded:)]) [dest draggingEnded:sender];
    } else {
        _cr_dnd_send_exited(site); /* no data: no drop */
    }
    if (site->internal && g_dragSource) {
        g_dragSource->internalOp = !ok ? NSDragOperationNone :
            (site->lastOp != NSDragOperationNone ? site->lastOp : _cr_dnd_ops_from_actions(site->lastAction));
    }
    _cr_dnd_finish(site, ctx, ok, time);
}

void _cr_dnd_install_window(GtkWidget *toplevel, void *objc_window) {
    if (!toplevel || g_object_get_data(G_OBJECT(toplevel), "cr-dnd-site")) return;
    _CRDndSite *site = [[_CRDndSite alloc] init];
    site->window = (__bridge NSWindow *)objc_window;
    site->toplevel = toplevel;
    g_object_set_data_full(G_OBJECT(toplevel), "cr-dnd-site", (void *)CFBridgingRetain(site), _cr_dnd_release_cb);

    GtkTargetEntry targets[] = {
        { (gchar *)"application/x-apekitten-drag", GTK_TARGET_SAME_APP, 1 },
        { (gchar *)"text/uri-list", 0, 2 },
        { (gchar *)"text/plain;charset=utf-8", 0, 3 },
        { (gchar *)"UTF8_STRING", 0, 3 },
        { (gchar *)"text/plain", 0, 3 },
    };
    gtk_drag_dest_set(toplevel, (GtkDestDefaults)0, targets, G_N_ELEMENTS(targets),
                      (GdkDragAction)(GDK_ACTION_COPY | GDK_ACTION_MOVE | GDK_ACTION_LINK));
    gtk_drag_dest_set_track_motion(toplevel, TRUE);
    g_signal_connect(toplevel, "drag-motion", G_CALLBACK(_cr_dnd_motion_cb), objc_window);
    g_signal_connect(toplevel, "drag-leave", G_CALLBACK(_cr_dnd_leave_cb), objc_window);
    g_signal_connect(toplevel, "drag-drop", G_CALLBACK(_cr_dnd_drop_cb), objc_window);
    g_signal_connect(toplevel, "drag-data-received", G_CALLBACK(_cr_dnd_data_received_cb), objc_window);
}

/* A GtkEntry is a drop site for text, and it answers every drag over it, also with "no" where it cannot take the drop (it
   is not editable, or the drag has no text). GTK then asks none of the widgets around it, and the pass-through windows of
   an inert entry make no difference, because GTK looks for the drop site by the places of the widgets: a table took no
   drop where the pointer was on the text of a row. In AppKit a field which does not take the drag leaves it to the views
   around it. So the entry is passed over unless the text can go into it. */
static gboolean _cr_entry_leaves_drag(GtkWidget *entry, GdkDragContext *context) {
    return g_object_get_data(G_OBJECT(entry), CR_ENTRY_INERT_KEY) || !gtk_editable_get_editable(GTK_EDITABLE(entry)) ||
           gtk_drag_dest_find_target(entry, context, NULL) == GDK_NONE;
}

/* (the entry's own handlers come after these, unless the emission stops: FALSE is then the answer) */
static gboolean _cr_entry_drag_motion_cb(GtkWidget *entry, GdkDragContext *context, gint x, gint y, guint time, gpointer ud) {
    (void)x; (void)y; (void)time; (void)ud;
    if (_cr_entry_leaves_drag(entry, context)) g_signal_stop_emission_by_name(entry, "drag-motion");
    return FALSE;
}

static gboolean _cr_entry_drag_drop_cb(GtkWidget *entry, GdkDragContext *context, gint x, gint y, guint time, gpointer ud) {
    (void)x; (void)y; (void)time; (void)ud;
    if (_cr_entry_leaves_drag(entry, context)) g_signal_stop_emission_by_name(entry, "drag-drop");
    return FALSE;
}

void _cr_dnd_install_entry(GtkWidget *entry) {
    g_signal_connect(entry, "drag-motion", G_CALLBACK(_cr_entry_drag_motion_cb), NULL);
    g_signal_connect(entry, "drag-drop", G_CALLBACK(_cr_entry_drag_drop_cb), NULL);
}

/* --- Source --- */

static void _cr_dnd_source_done(_CRDndSource *src) {
    if (src->toplevel) {
        if (src->dataGetId) g_signal_handler_disconnect(src->toplevel, src->dataGetId);
        if (src->endId) g_signal_handler_disconnect(src->toplevel, src->endId);
        if (src->failedId) g_signal_handler_disconnect(src->toplevel, src->failedId);
    }
    src->dataGetId = src->endId = src->failedId = 0;
    if (g_dragSource == src) g_dragSource = nil;
}

static void _cr_dnd_data_get_cb(GtkWidget *widget, GdkDragContext *ctx, GtkSelectionData *sel, guint info, guint time,
                                gpointer data) {
    (void)widget; (void)ctx; (void)info; (void)time;
    _CRDndSource *src = (__bridge _CRDndSource *)data;
    GdkAtom target = gtk_selection_data_get_target(sel);
    char *name = gdk_atom_name(target);
    if (name && strcmp(name, kInternalTarget.UTF8String) == 0) {
        const char *m = kInternalMarker.UTF8String;
        gtk_selection_data_set(sel, target, 8, (const guchar *)m, (gint)strlen(m));
    } else if (name && strcmp(name, "text/uri-list") == 0 && src->uris.count > 0) {
        /* what the pasteboard writers carry: the data goes to a program which may be a file manager (copy only) */
        gchar **uris = g_new0(gchar *, src->uris.count + 1);
        for (NSUInteger i = 0; i < src->uris.count; i++) uris[i] = (gchar *)[src->uris[i] UTF8String];
        gtk_selection_data_set_uris(sel, uris);
        g_free(uris); /* the strings are the NSStrings' */
    } else if (name && src->text && _cr_dnd_is_text_target([NSString stringWithUTF8String:name])) {
        gtk_selection_data_set_text(sel, [src->text UTF8String], -1);
    }
    g_free(name);
}

static gboolean _cr_dnd_failed_cb(GtkWidget *widget, GdkDragContext *ctx, GtkDragResult result, gpointer data) {
    (void)widget; (void)ctx; (void)result;
    _CRDndSource *src = (__bridge _CRDndSource *)data;
    src->failed = YES;
    return FALSE; /* GTK's own animation back to the start */
}

static void _cr_dnd_end_cb(GtkWidget *widget, GdkDragContext *ctx, gpointer data) {
    _CRDndSource *src = (__bridge _CRDndSource *)data;
    NSDragOperation op = NSDragOperationNone;
    if (!src->failed) {
        GdkDragAction a = gdk_drag_context_get_selected_action(ctx);
        op = (a & GDK_ACTION_MOVE) ? NSDragOperationMove : (a & GDK_ACTION_COPY) ? NSDragOperationCopy :
             (a & GDK_ACTION_LINK) ? NSDragOperationLink : NSDragOperationNone;
        /* a drop in this process: what its view answered (GTK's action is COPY for a drag which carries files) */
        if (src->internalOp != NSDragOperationNone) op = src->internalOp;
    }
    /* where the pointer is, in the screen coordinates of AppKit (Y up) */
    NSPoint where = NSZeroPoint;
    GdkDisplay *display = gtk_widget_get_display(widget);
    GdkSeat *seat = display ? gdk_display_get_default_seat(display) : NULL;
    GdkDevice *pointer = seat ? gdk_seat_get_pointer(seat) : NULL;
    if (pointer) {
        gint px = 0, py = 0;
        gdk_device_get_position(pointer, NULL, &px, &py);
        GdkMonitor *mon = gdk_display_get_primary_monitor(display);
        GdkRectangle geo = { 0, 0, 0, 0 };
        if (mon) gdk_monitor_get_geometry(mon, &geo);
        where = NSMakePoint(px, geo.height > 0 ? geo.height - py : py);
    }
    _CRDndSource *keep = src; /* the signal data is not retained by GTK: this is the one reference */
    _cr_dnd_source_done(src);
    id source = keep->source;
    NSDraggingSession *session = keep->session;
    if ([source respondsToSelector:@selector(draggingSession:endedAtPoint:operation:)]) {
        [source draggingSession:session endedAtPoint:where operation:op];
    }
}

/* The surface for gtk_drag_set_icon_surface. GTK keeps the surface and takes the hot spot from its device offset, and
   the offset also shifts what its icon window draws (a quarter of the image was visible); a copy of the image carries
   the offset instead. The icon has the size of its image in points (ptW x ptH; 0 means the pixels of the image) on
   screen, at the pixels of the scale of the window: a copy of ptW*scale pixels with that device scale (a 1x image at
   scale 2 is scaled up, a 2x image at scale 2 is copied as it is). The hot spot is in the pixels of the image and is
   returned in the pixels of the copy (the device offset is in device pixels). Without the scale GTK showed a 1x image
   blurry at scale 2 and the pixels of a 2x image twice too big. */
cairo_surface_t *_cr_dnd_icon_copy(cairo_surface_t *icon, double hotX, double hotY, double ptW, double ptH, double scale) {
    int iw = cairo_image_surface_get_width(icon), ih = cairo_image_surface_get_height(icon);
    if (scale < 1.0) scale = 1.0;
    if (ptW <= 0.0 || ptH <= 0.0) { ptW = iw; ptH = ih; }
    int cw = MAX(1, (int)lround(ptW * scale)), ch = MAX(1, (int)lround(ptH * scale));
    cairo_surface_t *copy = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, cw, ch);
    cairo_surface_set_device_scale(copy, (double)cw / ptW, (double)ch / ptH);
    cairo_t *cr = cairo_create(copy);
    cairo_scale(cr, ptW / iw, ptH / ih);
    cairo_set_source_surface(cr, icon, 0, 0);
    cairo_paint(cr);
    cairo_destroy(cr);
    cairo_surface_set_device_offset(copy, -hotX * cw / iw, -hotY * ch / ih);
    return copy;
}

/* Nothing to install for a view: the toplevel of the window is the drop site and looks for the views which registered,
   because a GTK 3 view widget has no window to be a drop site */
void _crb_view_register_drag_types(CRViewPeer peer, void *view, NSArray *types) {
    (void)peer; (void)view; (void)types;
}

void _crb_view_unregister_drag_types(CRViewPeer peer) {
    (void)peer;
}

void _crb_view_begin_drag(NSView *view, NSDraggingSession *session, NSArray<NSDraggingItem *> *items, NSEvent *event,
                          id source) {
    GtkWidget *widget = [view _gtkWidget];
    GtkWidget *toplevel = widget ? gtk_widget_get_toplevel(widget) : NULL;
    if (!toplevel || !GTK_IS_WINDOW(toplevel) || !gtk_widget_get_realized(toplevel)) return;
    if (g_dragSource) return; /* one drag at a time */

    NSDragOperation mask = _CRDragSourceMask(source, session, NSDraggingContextWithinApplication);
    GdkDragAction actions = _cr_dnd_actions_from_ops(mask);
    if (!actions) actions = GDK_ACTION_COPY;

    /* what other programs are offered: the file URLs only when the source allows copying outside of the application,
       and then the drag offers COPY and nothing else; text with the actions of the source */
    NSArray<NSString *> *uris = nil;
    NSString *text = nil;
    _CRDragOutboundData(items, &uris, &text);
    NSDragOperation outside = _CRDragSourceMask(source, session, NSDraggingContextOutsideApplication);
    if (!(outside & NSDragOperationCopy)) uris = nil;
    GdkDragAction outsideActions = _cr_dnd_actions_from_ops(outside);
    if (!outsideActions) text = nil;
    GdkDragAction inside = actions;
    if (uris.count > 0) actions = GDK_ACTION_COPY;
    else if (text) actions = outsideActions; /* a program which takes text is never offered more than the source allows */
    BOOL copyOnly = actions != inside; /* the actions say less than the source allows within the application */

    GtkTargetEntry entry = { (gchar *)"application/x-apekitten-drag", GTK_TARGET_SAME_APP, 1 };
    GtkTargetList *targets = gtk_target_list_new(&entry, 1);
    if (uris.count > 0) gtk_target_list_add(targets, gdk_atom_intern("text/uri-list", FALSE), 0, 2);
    if (text) {
        gtk_target_list_add(targets, gdk_atom_intern("text/plain;charset=utf-8", FALSE), 0, 3);
        gtk_target_list_add(targets, gdk_atom_intern("UTF8_STRING", FALSE), 0, 3);
        gtk_target_list_add(targets, gdk_atom_intern("text/plain", FALSE), 0, 3);
        gtk_target_list_add(targets, gdk_atom_intern("STRING", FALSE), 0, 3);
    }
    GdkEvent *gev = gtk_get_current_event();
    if (!gev) {
        /* not from an event (a timer, a test): GTK can only drag while the button is down */
        GdkSeat *seat = gdk_display_get_default_seat(gtk_widget_get_display(toplevel));
        GdkModifierType state = 0;
        gdk_window_get_device_position(gtk_widget_get_window(toplevel), gdk_seat_get_pointer(seat), NULL, NULL, &state);
        if (!(state & GDK_BUTTON1_MASK)) {
            gtk_target_list_unref(targets);
            return; /* the items are on the pasteboard, as on GTK 4 without a pointer */
        }
    }
    GdkDragContext *ctx = gtk_drag_begin_with_coordinates(toplevel, targets, actions, GDK_BUTTON_PRIMARY, gev, -1, -1);
    if (gev) gdk_event_free(gev);
    gtk_target_list_unref(targets);
    /* the router must not take the pointer's movement for a drag of the view: GTK has the pointer now */
    _cr_input_drag_started(toplevel);
    if (!ctx) return;

    _CRDndSource *src = [[_CRDndSource alloc] init];
    src->session = session;
    src->source = source;
    src->toplevel = toplevel;
    src->context = ctx;
    src->uris = uris;
    src->text = text;
    src->copyOnly = copyOnly;
    src->withinMask = mask;
    g_dragSource = src;
    /* the signal data are the object itself: it is alive until drag-end releases g_dragSource, which is the last use */
    src->dataGetId = g_signal_connect(toplevel, "drag-data-get", G_CALLBACK(_cr_dnd_data_get_cb), (__bridge void *)src);
    src->endId = g_signal_connect(toplevel, "drag-end", G_CALLBACK(_cr_dnd_end_cb), (__bridge void *)src);
    src->failedId = g_signal_connect(toplevel, "drag-failed", G_CALLBACK(_cr_dnd_failed_cb), (__bridge void *)src);

    double hx = 0, hy = 0, ptW = 0, ptH = 0;
    cairo_surface_t *icon = _cr_dnd_picture(view, items, event, &ptW, &ptH, &hx, &hy);
    if (icon) {
        cairo_surface_t *copy = _cr_dnd_icon_copy(icon, hx, hy, ptW, ptH, gtk_widget_get_scale_factor(toplevel));
        gtk_drag_set_icon_surface(ctx, copy);
        cairo_surface_destroy(copy);
    }
}
