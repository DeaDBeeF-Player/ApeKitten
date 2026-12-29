/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _cr_internal_gtk.h: the internals of the GTK backend, for the files under gtk/, gtk3/, gtk4/ and for the tests of the
 * backend. It includes _CRAppKitInternal.h, what the shared code declares.
 */
#ifndef APEKITTEN_CR_INTERNAL_GTK_H
#define APEKITTEN_CR_INTERNAL_GTK_H

#import <AppKit/AppKit.h>
#import "_cr_gtk.h"
#import "_cr_backend.h"
#import "_cr_events_gtk.h"
#import "../_CRAppKitInternal.h"

/* A nested loop which waits for the user (a context menu) is registered while it runs, so that terminating
   the application quits it as well */
extern void _CRNestedLoopRegister(GMainLoop *loop);
extern void _CRNestedLoopUnregister(GMainLoop *loop);
/* Runs a nested loop which waits for the user (alert, panel, menu): registered while it runs, and SIGTERM/SIGINT
   terminate the application even when the program never calls -[NSApplication run] */
extern void _CRNestedLoopRun(GMainLoop *loop);
#if CR_GTK == 3
/* A menu of the program is open, and no other program has got the focus since (gtk/CRApp.m) */
extern BOOL _cr_menu_has_focus(void);
#endif
extern GtkWidget *_CRMenuCreateMenuBarWidget(NSMenu *menu, GtkWidget *actionTargetWidget);
/* A GtkImage showing an NSImage, or NULL (pixelSize 0: the size of the picture) */
extern GtkWidget *_cr_image_widget_for_nsimage(NSImage *image, int pixelSize);
extern GtkWidget *_cr_trimmed_image_widget_for_nsimage(NSImage *image, int size, NSColor *tint, BOOL trim);
extern void _CRDisconnectWidgetSignals(GtkWidget *widget, gpointer data);
extern void _CRDisconnectWidgetTreeSignals(GtkWidget *widget, gpointer data);
/* The CSS declarations of a font (family, absolute size, weight), to be freed with g_free (gtk/CRControl.m) */
extern char *_cr_font_declarations(NSFont *font);
/* The text of the widget and of the widgets in it has the font of its style each time it comes into a window
   (gtk/CRControl.m) */
extern void _cr_widget_keep_font(GtkWidget *widget);
#if CR_GTK == 3
/* The leave event of the window comes from the expansion tool tip, which was shown under the pointer: the pointer is where
   it was (gtk3/CRExpansionTip.m) */
extern gboolean _cr_expansion_tip_made_leave(GtkWidget *toplevel, const GdkEvent *event);
#endif
/* The undo history of a text view the user has made (gtk/CRTextView.m): whether there is a change to undo or redo, and
   undoing or redoing the last one. */
extern gboolean _cr_text_view_can_undo(GtkWidget *view, gboolean redo);
extern void _cr_text_view_undo(GtkWidget *view, gboolean redo);

/* -[NSWorkspace activateFileViewerSelectingURLs:] (gtk/CRWorkspace.m): shows the items in the file manager.
   `call` asks the file manager for it (the D-Bus call org.freedesktop.FileManager1.ShowItems when nil) with the URIs of
   all the file URLs, and tells the reply block whether it worked, now or later; when it did not, `open` (the default
   handler when nil) gets the URI of the folder to open: the parent folder of the first item, or the item itself when it
   is a folder. Both blocks are injectable for the tests. */
extern void _CRWorkspaceShowItems(NSArray<NSURL *> *urls,
                                  void (^call)(NSArray<NSString *> *uris, void (^reply)(BOOL ok)),
                                  void (^open)(NSString *uri));
/* The production `call` of the above: the session bus, 2 second timeout, the reply on the main loop */
extern void _CRWorkspaceDBusShowItems(NSArray<NSString *> *uris, void (^reply)(BOOL ok));

/* The system calls of -[NSWorkspace recycleURLs:completionHandler:] (gtk/CRTrashSystem.m: lstat, g_file_trash, and
   the user's trash directory, to be freed). The test program links mocks in place of that file. */
struct stat;
extern int _CRSystemStat(const char *path, struct stat *info);
extern gboolean _CRSystemTrash(GFile *file, GError **error);
extern char *_CRSystemTrashDirectory(void);

/* What the items of a drag carry out to other programs (URIs, text): both backends build what the drag offers from them
   (gtk/CRView.m) */
extern void _CRDragOutboundData(NSArray<NSDraggingItem *> *items, NSArray<NSString *> **uris, NSString **text);

#if CR_GTK == 4
/* The modifier keys held for the event a gesture is handling (gtk4/CRViewInput.m) */
extern NSEventModifierFlags _cr_gesture_modifiers(GtkGesture *gesture);
/* What a GTK 4 drag offers for the items (gtk4/CRViewDnd.m): the content provider and the actions of the GdkDrag; see
   there */
extern GdkContentProvider *_CRDragContentProvider(NSArray<NSDraggingItem *> *items, id source, NSDraggingSession *session,
                                                  GdkDragAction *actions, NSDragOperation *within, BOOL *restricted);
#endif

/* The picture of a drag (all the dragging items with a picture, seen through, with their number; _CRDragPicture) as a
   surface in its own pixels (the caller does not release it), with its size in points and where the pointer is on it
   in those pixels; NULL when no item has a picture (gtk/CRView.m) */
extern cairo_surface_t *_cr_dnd_picture(NSView *view, NSArray<NSDraggingItem *> *items, NSEvent *event, double *ptW,
                                        double *ptH, double *hotX, double *hotY);

#if CR_GTK == 3
/* Drag and drop on GTK 3 (gtk3/CRInput.m, gtk3/CRDnd.m): the NSView under a point of the toplevel (hit tested, nil if
   none) and the point in window coordinates (Y up), asked by the drop site of the toplevel. */
extern NSView *_cr_input_view_at(GtkWidget *toplevel, double x, double y);
extern NSPoint _cr_input_window_point(GtkWidget *toplevel, double x, double y);
/* The drag icon of a drag (_crb_view_begin_drag): a copy of the image (hot spot hotX, hotY in its pixels) which GTK shows ptW x ptH
   points big at the device scale `scale` (gtk3/CRDnd.m; a function of its own for the tests). The caller releases it. */
extern cairo_surface_t *_cr_dnd_icon_copy(cairo_surface_t *icon, double hotX, double hotY, double ptW, double ptH,
                                          double scale);

#endif

/* Gives secondary clicks on a widget which belongs to the view, but has no view of its own (the rows of a table),
   to the view's -rightMouseDown: */
extern void _CRViewForwardSecondaryClicks(NSView *view, GtkWidget *widget);

/* Is the widget of a view a native control (a slider, a button, a text field)? A view widget, an image view and a
   container of views see the clicks themselves (gtk/CRView.m). */
extern gboolean _cr_widget_is_native_control(GtkWidget *widget);

/* The widget of a native control gives the view the secondary clicks it has an answer to, its context menu
   (gtk4/CRViewInput.m, gtk3/CRInput.m) */
extern void _cr_control_install_menu_click(GtkWidget *widget, void *view);

/* The layout has measured the width of the widget: a button with a frame and only a picture gets its padding added,
   which it does not have in the style sheet (gtk/CRControl.m). Nothing happens for other widgets. The least width of
   the picture's room is the one of the default themes. */
#define CR_PICTURE_BUTTON_PADDING 8
#if CR_GTK == 3
#define CR_PICTURE_BUTTON_MIN_WIDTH 16
#else
#define CR_PICTURE_BUTTON_MIN_WIDTH 24
#endif
extern void _cr_button_measured(GtkWidget *widget, int *minimum, int *natural);

/* Debugging aid, see docs/DEBUGGING.md (gtk/CRDebug.m) */
extern void CRDebugDumpWidgetTrees(void);

/* The focus policy of the widget of a view (gtk/CRView.m); input is dispatched by the functions of _CREvents.h */
extern void _CRViewApplyFocusPolicy(NSView *view, GtkWidget *widget);
/* The segments of a control are one Tab stop: the segment which has the focus, else the one which is on, else the first
   which is enabled (gtk/CRSegmented.m). NULL: no segmented control, or no such segment. */
extern GtkWidget *_cr_segmented_tab_stop(GtkWidget *widget);
/* Only that segment is focusable */
extern void _cr_segmented_update_tab_stop(GtkWidget *box);

/* The window a widget is in, found through its GTK root, and the GtkWindow of a window peer, NULL for NULL or one
   which is destroyed (gtk/CRWindow.m) */
extern NSWindow *_cr_window_for_widget(GtkWidget *widget);
extern GtkWidget *_cr_window_peer_widget(CRWindowPeer peer);
#if CR_GTK == 3
/* The window peer of a popup (gtk3/CRPopup.m) over a new GTK_WINDOW_POPUP */
extern CRWindowPeer _cr_popup_window_peer_create(GtkWidget *popup, void *window, NSSize size);
/* Before a window comes to the front (NULL) or goes. On Wayland a popup which is closed, but still fades away, has the grab
   until it is gone: a compositor (sway) which maps a window meanwhile gives it no keys, also not afterwards. So it goes at
   once. And the popups over a window have to go before it. */
extern void _cr_popups_make_way(GtkWidget *going);

/* The modern menus which take the place of those of a native widget; NO: there are none, the widget is to show its own.
   The list of a pop-up button (gtk/CRControl.m), whose combo box was pressed... */
extern BOOL _cr_combo_open_modern_menu(GtkWidget *combo, unsigned button);
/* ...that of a combo box (gtk/CRTextField.m), if the point (window coordinates) is on the arrow of its entry... */
extern BOOL _cr_combo_box_open_modern_list(GtkWidget *entry, NSPoint point, unsigned button);
/* ...and the menu of a text widget (gtk/CRTextField.m) at a point (window coordinates) */
extern BOOL _cr_text_open_modern_menu(GtkWidget *text, NSPoint point, unsigned button);
/* The keys for the menu of a text widget (the Menu key, Shift+F10) open the modern one */
extern void _cr_text_connect_menu_keys(GtkWidget *text);
/* Before the focus of a window moves to this widget (NULL: to none): a text whose picker of emoji gets it keeps its edit */
extern void _cr_text_focus_will_move(GtkWindow *window, GtkWidget *focus);
/* The focus has moved from the text which is the first responder into GTK's picker of emoji at it: that is no change of the
   first responder (gtk/CRTextField.m) */
extern BOOL _cr_text_keeps_responder(NSWindow *window, GtkWidget *focus);
#endif

@interface NSView (CRGtkGeometry)
/* The widget of the view (its peer), NULL if it has none */
- (GtkWidget *)_gtkWidget;
/* Mouse events carry window coordinates (Y up); these map from and to this view's widget (Y down) */
- (NSPoint)_windowPointFromGtkX:(double)x y:(double)y;
- (NSPoint)_gtkPointFromViewPoint:(NSPoint)p;
@end

@interface NSWindow (CRGtk)
- (GtkWidget *)_gtkWindowWidget;
@end

/* What the file dialog of a panel is given (CRPanels.m), read back from a dialog made and let go, not shown: the keys
   "title", "accept", "folder", "name", "patterns", and on GTK 3 "message" and "createFolders". For the tests. */
extern NSDictionary *_cr_file_dialog_describe(NSSavePanel *panel);

/* The save dialog while it waits for the answer to a question of ours, which belongs over it; else NULL (CRPanels.m) */
extern GtkWidget *_cr_panel_asking_dialog(void);

#endif /* APEKITTEN_CR_INTERNAL_GTK_H */
