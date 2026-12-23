/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The pasteboard and drag and drop of the Win32 backend. The clipboard is that of win32/clipboard_mock.c. A drop of
 * another program is made by calling the window's drop target with a data object, and a drag of this program runs with
 * a loop of the test's own in the place of DoDragDrop, which calls the same drop target: nothing moves the pointer.
 */
#ifdef _WIN32

#define COBJMACROS
#import "../ApeKitten/AppKit/win32/_cr_win32_ui.h"
#import "../ApeKitten/AppKit/win32/_cr_win32_drag.h"
#import "../ApeKitten/AppKit/backend/_crb_theme.h"
#import "win32/clipboard_mock.h"
#import "test_harness.h"
#include <ole2.h>
#include <stdlib.h>
#include <string.h>
#undef interface /* (COM's, which would take @interface) */

extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);

static void pump(void) {
    _CRPlatformPumpMainLoop(40);
}

static NSData *utf8(NSString *s) {
    return [NSData dataWithBytes:s.UTF8String length:strlen(s.UTF8String)];
}

/* --- A program's own class on the pasteboard, as a keyed archive --- */

static NSString *const kTrackType = @"test.track";

@interface CRTestTrack : NSObject <NSPasteboardReading, NSPasteboardWriting, NSSecureCoding> {
@public
    NSInteger number;
}
@end

@implementation CRTestTrack
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super init];
    if (self) number = [coder decodeIntegerForKey:@"number"];
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeInteger:number forKey:@"number"]; }
+ (NSArray<NSPasteboardType> *)readableTypesForPasteboard:(NSPasteboard *)board { return @[ kTrackType ]; }
+ (NSPasteboardReadingOptions)readingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)board {
    return NSPasteboardReadingAsKeyedArchive;
}
- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)board { return @[ kTrackType ]; }
- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    return [NSKeyedArchiver archivedDataWithRootObject:self];
}
@end

static CRTestTrack *track(NSInteger number) {
    CRTestTrack *t = [[CRTestTrack alloc] init];
    t->number = number;
    return t;
}

/* --- Clipboard formats as another program would make them --- */

static NSData *drop_files(NSArray<NSString *> *paths) {
    uint32_t header[5] = { 20, 0, 0, 0, 1 };
    unsigned char data[4096];
    size_t length = sizeof(header);
    memcpy(data, header, sizeof(header));
    for (NSString *path in paths) {
        WCHAR *wide = _cr_win32_wstring(path);
        size_t bytes = (wcslen(wide) + 1) * sizeof(WCHAR);
        memcpy(data + length, wide, bytes);
        length += bytes;
        free(wide);
    }
    memset(data + length, 0, sizeof(WCHAR));
    return [NSData dataWithBytes:data length:length + sizeof(WCHAR)];
}

static NSData *wide_text(const WCHAR *text) {
    return [NSData dataWithBytes:text length:(wcslen(text) + 1) * sizeof(WCHAR)];
}

/* --- The pasteboard --- */

static void test_pasteboard_clipboard(void) {
    NSPasteboard *board = [NSPasteboard generalPasteboard];
    NSInteger before = board.changeCount;
    [board clearContents];
    ASSERT_TRUE(board.changeCount > before);
    ASSERT_EQ(cr_mock_clipboard_count(), 0);

    ASSERT_TRUE([board setString:@"one\ntwo \u00e9" forType:NSPasteboardTypeString]);
    const _CRClipData *text = cr_mock_clipboard(CF_UNICODETEXT);
    ASSERT_TRUE(text != NULL);
    ASSERT_TRUE(wcscmp(text->bytes, L"one\r\ntwo \u00e9") == 0);

    /* a program's own objects and files: all items come back, other programs get the files */
    [board clearContents];
    NSURL *file = [NSURL fileURLWithPath:@"C:/no such folder/a b \u00e9.mp3"];
    BOOL written = [board writeObjects:@[ track(7), file, track(8) ]];
    ASSERT_TRUE(written);
    const _CRClipData *files = cr_mock_clipboard(CF_HDROP);
    ASSERT_TRUE(files != NULL);
    ASSERT_TRUE(wcscmp((const WCHAR *)((const char *)files->bytes + 20), L"C:\\no such folder\\a b \u00e9.mp3") == 0);
    ASSERT_TRUE(cr_mock_clipboard(CF_UNICODETEXT) == NULL);
    ASSERT_TRUE(cr_mock_clipboard(_cr_win32_private_format()) != NULL);

    /* read as another process of the library would: from the clipboard, not from what is kept here */
    NSDictionary *formats = @{ @(_cr_win32_private_format()) :
        [NSData dataWithBytes:cr_mock_clipboard(_cr_win32_private_format())->bytes
                       length:cr_mock_clipboard(_cr_win32_private_format())->length] };
    NSArray *items = _cr_win32_decode_items(formats);
    ASSERT_EQ(items.count, 3);

    NSArray<CRTestTrack *> *tracks = [board readObjectsForClasses:@[ CRTestTrack.class ] options:@{}];
    ASSERT_EQ(tracks.count, 2);
    ASSERT_EQ(tracks[0]->number, 7);
    ASSERT_EQ(tracks[1]->number, 8);
    NSArray<NSURL *> *urls = [board readObjectsForClasses:@[ NSURL.class ] options:@{}];
    ASSERT_EQ(urls.count, 1);
    ASSERT_STR_EQ(urls[0].path.UTF8String, "C:/no such folder/a b \u00e9.mp3");
    ASSERT_TRUE([board.types containsObject:NSFilenamesPboardType]);
    ASSERT_TRUE([board canReadItemWithDataConformingToTypes:@[ kTrackType ]]);
}

static void test_pasteboard_of_another_program(void) {
    NSPasteboard *board = [NSPasteboard generalPasteboard];
    [board clearContents];
    [board writeObjects:@[ track(1) ]];
    NSInteger count = board.changeCount;

    NSData *files = drop_files(@[ @"C:\\music\\first.flac", @"\\\\server\\share\\second \u00e9.mp3" ]);
    NSData *text = wide_text(L"two\r\nlines");
    _CRClipData data[2] = { { CF_HDROP, files.bytes, files.length }, { CF_UNICODETEXT, text.bytes, text.length } };
    _cr_clipboard_write(data, 2);

    ASSERT_TRUE(board.changeCount > count);
    ASSERT_TRUE([board dataForType:kTrackType] == nil);
    ASSERT_STR_EQ([board stringForType:NSPasteboardTypeString].UTF8String, "two\nlines");
    NSArray<NSString *> *paths = [board propertyListForType:NSFilenamesPboardType];
    ASSERT_EQ(paths.count, 2);
    ASSERT_STR_EQ(paths[0].UTF8String, "C:/music/first.flac");
    ASSERT_STR_EQ(paths[1].UTF8String, "//server/share/second \u00e9.mp3");
    ASSERT_EQ([board readObjectsForClasses:@[ NSURL.class ] options:@{}].count, 2);

    /* a private format which is cut off, and a list of files with no end, are not trusted */
    const char broken[] = "CRPB\x02\0\0\0\x01\0\0\0\xff\xff\0\0";
    _CRClipData bad[2] = { { _cr_win32_private_format(), broken, sizeof(broken) }, { CF_HDROP, files.bytes, 24 } };
    _cr_clipboard_write(bad, 2);
    ASSERT_TRUE([board dataForType:kTrackType] == nil);
    ASSERT_EQ([board readObjectsForClasses:@[ CRTestTrack.class ] options:@{}].count, 0);
}

static void test_pasteboard_private(void) {
    NSPasteboard *board = [NSPasteboard pasteboardWithName:@"test.private"];
    unsigned long before = _cr_clipboard_sequence();
    [board clearContents];
    [board writeObjects:@[ @"private" ]];
    ASSERT_EQ(_cr_clipboard_sequence(), before);
    ASSERT_STR_EQ([[board readObjectsForClasses:@[ NSString.class ] options:@{}].firstObject UTF8String], "private");
}

/* --- Windows and their drop targets --- */

static NSWindow *new_window(int width, int height) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    [window makeKeyAndOrderFront:nil];
    return window;
}

/* The drop target the window has given the system */
static IDropTarget *target_of(HWND hwnd) {
    return (IDropTarget *)GetPropW(hwnd, L"OleDropTargetInterface");
}

/* A point of the window, in points from its top left: on the screen, and as a message's */
static POINTL screen_at(HWND hwnd, double x, double y) {
    double scale = GetDpiForWindow(hwnd) / 96.0;
    POINT p = { (LONG)(x * scale), (LONG)(y * scale) };
    ClientToScreen(hwnd, &p);
    POINTL l = { p.x, p.y };
    return l;
}

static void post_at(HWND hwnd, UINT message, WPARAM wparam, double x, double y) {
    double scale = GetDpiForWindow(hwnd) / 96.0;
    PostMessageW(hwnd, message, wparam, MAKELPARAM((int)(x * scale), (int)(y * scale)));
}

/* --- A view which is a destination and a source --- */

@interface CRDragView : NSView <NSDraggingSource> {
@public
    NSMutableArray<NSString *> *log;
    NSDragOperation answer, mask, lastMask, outside, ended;
    NSPoint location;
    NSArray<NSString *> *paths;
    NSInteger number;
    id from;
    NSEventModifierFlags flags;
    NSArray<id<NSPasteboardWriting>> *writers;
    BOOL still; /* wantsPeriodicDraggingUpdates: NO */
}
@end

@implementation CRDragView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        log = [NSMutableArray array];
        answer = NSDragOperationMove;
        mask = NSDragOperationCopy | NSDragOperationMove | NSDragOperationGeneric;
        outside = NSDragOperationCopy;
        number = -1;
    }
    return self;
}
- (void)saw:(id<NSDraggingInfo>)info {
    location = [self convertPoint:info.draggingLocation fromView:nil];
    lastMask = info.draggingSourceOperationMask;
    from = info.draggingSource;
    flags = NSEvent.modifierFlags;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    [log addObject:@"entered"];
    [self saw:sender];
    return answer;
}
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    [log addObject:@"updated"];
    [self saw:sender];
    return answer;
}
- (BOOL)wantsPeriodicDraggingUpdates { return !still; }
- (void)draggingExited:(id<NSDraggingInfo>)sender { [log addObject:@"exited"]; }
- (void)draggingEnded:(id<NSDraggingInfo>)sender { [log addObject:@"ended"]; }
- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender {
    [log addObject:@"prepare"];
    return YES;
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    [log addObject:@"perform"];
    [self saw:sender];
    NSPasteboard *board = sender.draggingPasteboard;
    paths = [board.types containsObject:NSFilenamesPboardType] ? [board propertyListForType:NSFilenamesPboardType]
                                                                : nil;
    CRTestTrack *t = [board readObjectsForClasses:@[ CRTestTrack.class ] options:@{}].firstObject;
    number = t ? t->number : -1;
    return YES;
}
- (void)concludeDragOperation:(id<NSDraggingInfo>)sender { [log addObject:@"conclude"]; }

- (void)mouseDown:(NSEvent *)event { [log addObject:@"down"]; }
- (void)mouseUp:(NSEvent *)event { [log addObject:@"up"]; }
- (void)mouseDragged:(NSEvent *)event {
    if (!writers) return;
    [log addObject:@"drag"];
    NSMutableArray *items = [NSMutableArray array];
    NSPoint at = [self convertPoint:event.locationInWindow fromView:nil];
    for (id<NSPasteboardWriting> writer in writers) {
        NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:writer];
        [item setDraggingFrame:NSMakeRect(at.x - 16, at.y - 16, 32, 32)
                      contents:items.count ? nil : [NSImage imageNamed:NSImageNameMultipleDocuments]];
        [items addObject:item];
    }
    writers = nil;
    [self beginDraggingSessionWithItems:items event:event source:self];
}
- (NSDragOperation)draggingSession:(NSDraggingSession *)session
    sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    return context == NSDraggingContextWithinApplication ? mask : outside;
}
- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)point
              operation:(NSDragOperation)operation {
    [log addObject:@"session-ended"];
    ended = operation;
}
@end

static NSString *joined(CRDragView *view) {
    NSString *s = [view->log componentsJoinedByString:@","];
    [view->log removeAllObjects];
    return s;
}

/* Two views side by side, each 100x100; the right one takes files and tracks */
static NSWindow *two_views(CRDragView **left, CRDragView **right) {
    NSWindow *window = new_window(200, 100);
    *left = [[CRDragView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)];
    *right = [[CRDragView alloc] initWithFrame:NSMakeRect(100, 0, 100, 100)];
    [window.contentView addSubview:*left];
    [window.contentView addSubview:*right];
    [*right registerForDraggedTypes:@[ kTrackType, NSFilenamesPboardType ]];
    pump();
    return window;
}

/* --- Drops of another program --- */

static void test_drop_files(void) {
    CRDragView *left, *right;
    NSWindow *window = two_views(&left, &right);
    HWND hwnd = _cr_win32_window_hwnd(window);
    IDropTarget *target = target_of(hwnd);
    ASSERT_TRUE(target != NULL);
    NSData *files = drop_files(@[ @"C:\\no such folder\\one.mp3", @"C:\\no such folder\\two.mp3" ]);
    _CRClipData data = { CF_HDROP, files.bytes, files.length };
    IDataObject *object = _cr_ole_data_create(&data, 1);
    DWORD allowed = DROPEFFECT_COPY | DROPEFFECT_MOVE | DROPEFFECT_LINK;

    DWORD effect = allowed;
    IDropTarget_DragEnter(target, object, MK_LBUTTON, screen_at(hwnd, 40, 30), &effect);
    ASSERT_EQ(effect, DROPEFFECT_NONE); /* the left view has registered nothing */
    ASSERT_STR_EQ(joined(left).UTF8String, "");

    effect = allowed;
    IDropTarget_DragOver(target, MK_LBUTTON, screen_at(hwnd, 140, 30), &effect);
    ASSERT_EQ(effect, DROPEFFECT_COPY); /* the view says move: never for another program's files */
    ASSERT_STR_EQ(joined(right).UTF8String, "entered");
    ASSERT_EQ(right->lastMask, NSDragOperationCopy);
    ASSERT_TRUE(right->from == nil);
    ASSERT_DOUBLE_EQ(right->location.x, 40, 1);
    ASSERT_DOUBLE_EQ(right->location.y, 70, 1);
    ASSERT_EQ(right->flags, 0);

    effect = allowed;
    IDropTarget_DragOver(target, MK_LBUTTON | MK_ALT, screen_at(hwnd, 140, 30), &effect);
    ASSERT_STR_EQ(joined(right).UTF8String, "updated");
    ASSERT_EQ(right->flags, NSEventModifierFlagOption);
    ASSERT_EQ(NSEvent.modifierFlags, 0); /* the drag's keys are those of its own calls */

    /* a view which wants no periodic updates hears of changes only */
    right->still = YES;
    effect = allowed;
    IDropTarget_DragOver(target, MK_LBUTTON | MK_ALT, screen_at(hwnd, 140, 30), &effect);
    ASSERT_EQ(effect, DROPEFFECT_COPY);
    ASSERT_STR_EQ(joined(right).UTF8String, "");
    effect = allowed;
    IDropTarget_DragOver(target, MK_LBUTTON | MK_ALT, screen_at(hwnd, 150, 30), &effect);
    ASSERT_STR_EQ(joined(right).UTF8String, "updated");

    effect = allowed;
    IDropTarget_DragOver(target, MK_LBUTTON, screen_at(hwnd, 40, 30), &effect);
    ASSERT_EQ(effect, DROPEFFECT_NONE);
    ASSERT_STR_EQ(joined(right).UTF8String, "exited");
    effect = allowed;
    IDropTarget_DragOver(target, MK_LBUTTON, screen_at(hwnd, 140, 30), &effect);
    IDropTarget_DragLeave(target);
    ASSERT_STR_EQ(joined(right).UTF8String, "entered,exited");

    effect = allowed;
    IDropTarget_DragEnter(target, object, MK_LBUTTON, screen_at(hwnd, 140, 30), &effect);
    effect = allowed;
    IDropTarget_Drop(target, object, 0, screen_at(hwnd, 140, 30), &effect);
    ASSERT_EQ(effect, DROPEFFECT_COPY);
    ASSERT_STR_EQ(joined(right).UTF8String, "entered,prepare,perform,conclude,ended");
    ASSERT_EQ(right->paths.count, 2);
    ASSERT_STR_EQ(right->paths[1].UTF8String, "C:/no such folder/two.mp3");

    /* a source which only offers to move gets nothing */
    effect = DROPEFFECT_MOVE;
    IDropTarget_DragEnter(target, object, MK_LBUTTON, screen_at(hwnd, 140, 30), &effect);
    ASSERT_EQ(effect, DROPEFFECT_NONE);
    IDropTarget_DragLeave(target);

    /* files are not taken by a view which registered something else */
    [right registerForDraggedTypes:@[ kTrackType ]];
    [right->log removeAllObjects];
    effect = allowed;
    IDropTarget_DragEnter(target, object, MK_LBUTTON, screen_at(hwnd, 140, 30), &effect);
    ASSERT_EQ(effect, DROPEFFECT_NONE);
    ASSERT_STR_EQ(joined(right).UTF8String, "");
    IDropTarget_DragLeave(target);

    _cr_ole_data_release(object);
    [window close];
}

@interface CRPerformOnlyView : NSView {
@public
    int performed;
}
@end
@implementation CRPerformOnlyView
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    (void)sender;
    performed++;
    return YES;
}
@end

/* A view with neither draggingEntered: nor draggingUpdated: takes no drag, as measured on macOS (NSView's own
   draggingEntered: answers "no operation") */
static void test_view_without_an_answer_takes_no_drag(void) {
    NSWindow *window = new_window(200, 100);
    CRPerformOnlyView *view = [[CRPerformOnlyView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    [window.contentView addSubview:view];
    [view registerForDraggedTypes:@[ NSFilenamesPboardType ]];
    pump();
    HWND hwnd = _cr_win32_window_hwnd(window);
    IDropTarget *target = target_of(hwnd);
    ASSERT_TRUE(target != NULL);
    NSData *files = drop_files(@[ @"C:\\no such folder\\one.mp3" ]);
    _CRClipData data = { CF_HDROP, files.bytes, files.length };
    IDataObject *object = _cr_ole_data_create(&data, 1);
    DWORD effect = DROPEFFECT_COPY;
    IDropTarget_DragEnter(target, object, MK_LBUTTON, screen_at(hwnd, 40, 30), &effect);
    ASSERT_EQ(effect, DROPEFFECT_NONE);
    effect = DROPEFFECT_COPY;
    IDropTarget_DragOver(target, MK_LBUTTON, screen_at(hwnd, 50, 30), &effect);
    ASSERT_EQ(effect, DROPEFFECT_NONE);
    effect = DROPEFFECT_COPY;
    IDropTarget_Drop(target, object, 0, screen_at(hwnd, 50, 30), &effect);
    ASSERT_EQ(effect, DROPEFFECT_NONE);
    ASSERT_EQ(view->performed, 0);
    _cr_ole_data_release(object);
    [window close];
}

/* --- Drags of this program --- */

/* What the loop of the test does in the place of DoDragDrop */
static struct {
    int runs;
    HWND window;
    POINTL over;        /* where the pointer goes */
    DWORD keys;         /* held besides the button, which is let go at the drop */
    BOOL cancel;
    DWORD allowed, overEffect;
    BOOL image;         /* the picture of the drag was there */
    BOOL files, text;   /* formats of the data object */
    void (*during)(void);
} g_loop;

static long test_loop(void *object, void *source, uint32_t allowed, uint32_t *effect) {
    IDataObject *data = object;
    IDropSource *drop = source;
    IDropTarget *target = target_of(g_loop.window);
    /* a drag which no test of this suite started (one an earlier suite left pending) has no window to go over */
    if (!target) return DRAGDROP_S_CANCEL;
    g_loop.runs++;
    g_loop.allowed = allowed;
    FORMATETC format = { CF_HDROP, NULL, DVASPECT_CONTENT, -1, TYMED_HGLOBAL };
    g_loop.files = IDataObject_QueryGetData(data, &format) == S_OK;
    format.cfFormat = CF_UNICODETEXT;
    g_loop.text = IDataObject_QueryGetData(data, &format) == S_OK;
    g_loop.image = FindWindowW(L"ApeKittenDragImage", NULL) != NULL;
    if (IDropSource_QueryContinueDrag(drop, FALSE, MK_LBUTTON) != S_OK) return E_FAIL;

    DWORD result = allowed;
    IDropTarget_DragEnter(target, data, MK_LBUTTON | g_loop.keys, g_loop.over, &result);
    result = allowed;
    IDropTarget_DragOver(target, MK_LBUTTON | g_loop.keys, g_loop.over, &result);
    g_loop.overEffect = result;
    IDropSource_GiveFeedback(drop, result);
    if (g_loop.during) g_loop.during();
    if (g_loop.cancel) {
        IDropTarget_DragLeave(target);
        return IDropSource_QueryContinueDrag(drop, TRUE, MK_LBUTTON);
    }
    if (IDropSource_QueryContinueDrag(drop, FALSE, g_loop.keys) != DRAGDROP_S_DROP) return E_FAIL;
    if (result == DROPEFFECT_NONE) {
        IDropTarget_DragLeave(target);
        return DRAGDROP_S_DROP;
    }
    result = allowed;
    IDropTarget_Drop(target, data, g_loop.keys, g_loop.over, &result);
    *effect = result;
    return DRAGDROP_S_DROP;
}

/* A press on the left view and a movement, which starts the drag, and the loop's drop on the right one */
static void drag_left_to_right(HWND hwnd) {
    g_loop.window = hwnd;
    g_loop.over = screen_at(hwnd, 140, 30);
    post_at(hwnd, WM_LBUTTONDOWN, MK_LBUTTON, 40, 40);
    post_at(hwnd, WM_MOUSEMOVE, MK_LBUTTON, 60, 40);
    pump();
    pump();
}

static void test_drag_session(void) {
    CRDragView *left, *right;
    NSWindow *window = two_views(&left, &right);
    HWND hwnd = _cr_win32_window_hwnd(window);
    memset(&g_loop, 0, sizeof(g_loop));

    /* a move within the program */
    left->writers = @[ track(5) ];
    drag_left_to_right(hwnd);
    ASSERT_EQ(g_loop.runs, 1);
    ASSERT_TRUE(g_loop.image);
    ASSERT_TRUE(FindWindowW(L"ApeKittenDragImage", NULL) == NULL);
    ASSERT_TRUE(!g_loop.files && !g_loop.text);
    ASSERT_EQ(g_loop.overEffect, DROPEFFECT_MOVE);
    ASSERT_STR_EQ(joined(left).UTF8String, "down,drag,session-ended"); /* no mouseUp: */
    ASSERT_STR_EQ(joined(right).UTF8String, "entered,updated,prepare,perform,conclude,ended");
    ASSERT_TRUE(right->from == left);
    ASSERT_EQ(right->number, 5);
    ASSERT_EQ(right->lastMask, left->mask);
    ASSERT_EQ(left->ended, NSDragOperationMove);
    ASSERT_EQ(NSEvent.pressedMouseButtons & 1, 0);

    /* files go to other programs as copies only; here the move stays a move */
    left->writers = @[ track(6), [NSURL fileURLWithPath:@"C:/no such folder/x.mp3"] ];
    drag_left_to_right(hwnd);
    ASSERT_TRUE(g_loop.files);
    ASSERT_EQ(g_loop.allowed, DROPEFFECT_COPY);
    ASSERT_EQ(left->ended, NSDragOperationMove);
    ASSERT_EQ(right->paths.count, 1);

    /* a source which does not let anything leave the program offers no files to others */
    left->writers = @[ [NSURL fileURLWithPath:@"C:/no such folder/x.mp3"] ];
    left->outside = NSDragOperationNone;
    drag_left_to_right(hwnd);
    ASSERT_TRUE(!g_loop.files);
    ASSERT_EQ(right->paths.count, 1);
    left->outside = NSDragOperationCopy;
    [left->log removeAllObjects];
    [right->log removeAllObjects];

    /* Alt copies, as Option does */
    left->writers = @[ track(1) ];
    g_loop.keys = MK_ALT;
    drag_left_to_right(hwnd);
    ASSERT_EQ(right->lastMask, NSDragOperationCopy);
    ASSERT_EQ(left->ended, NSDragOperationCopy);

    /* Shift is Command: generic */
    left->writers = @[ track(1) ];
    g_loop.keys = MK_SHIFT;
    drag_left_to_right(hwnd);
    ASSERT_EQ(right->lastMask, NSDragOperationGeneric);
    ASSERT_EQ(left->ended, NSDragOperationGeneric);
    g_loop.keys = 0;

    /* Escape */
    left->writers = @[ track(1) ];
    g_loop.cancel = YES;
    [right->log removeAllObjects];
    left->ended = NSDragOperationEvery;
    drag_left_to_right(hwnd);
    ASSERT_EQ(left->ended, NSDragOperationNone);
    ASSERT_STR_EQ(joined(right).UTF8String, "entered,updated,exited");
    [window close];
}

/* --- Rows of tables and outlines --- */

@interface CRDragRows : NSObject <NSTableViewDataSource, NSTableViewDelegate> {
@public
    NSInteger rows, acceptedRow, endedCalls;
    NSTableViewDropOperation acceptedOperation;
    NSMutableArray<NSNumber *> *dragged;
    NSDragOperation ended;
}
@end

@implementation CRDragRows
- (instancetype)init {
    self = [super init];
    if (self) dragged = [NSMutableArray array];
    return self;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table { return rows; }
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    return [NSString stringWithFormat:@"row %d", (int)row];
}
- (id<NSPasteboardWriting>)tableView:(NSTableView *)table pasteboardWriterForRow:(NSInteger)row {
    return track(row);
}
- (NSDragOperation)tableView:(NSTableView *)table validateDrop:(id<NSDraggingInfo>)info proposedRow:(NSInteger)row
       proposedDropOperation:(NSTableViewDropOperation)operation {
    if (operation != NSTableViewDropAbove) [table setDropRow:row dropOperation:NSTableViewDropAbove];
    return NSDragOperationMove;
}
- (BOOL)tableView:(NSTableView *)table acceptDrop:(id<NSDraggingInfo>)info row:(NSInteger)row
    dropOperation:(NSTableViewDropOperation)operation {
    acceptedRow = row;
    acceptedOperation = operation;
    [dragged removeAllObjects];
    for (CRTestTrack *t in [info.draggingPasteboard readObjectsForClasses:@[ CRTestTrack.class ] options:@{}]) {
        [dragged addObject:@(t->number)];
    }
    return YES;
}
- (void)tableView:(NSTableView *)table draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)point
        operation:(NSDragOperation)operation {
    endedCalls++;
    ended = operation;
}
@end

static NSPoint row_point(NSTableView *table, int row, double fraction) {
    int x, y;
    _CRWin32View *v = _cr_win32_view([table _peer]);
    _cr_win32_view_origin(v, &x, &y);
    NSRect r = [table rectOfRow:row];
    return NSMakePoint(x + 30, y + r.origin.y + r.size.height * fraction);
}

static NSWindow *g_tableWindow;
static int g_mark[2]; /* a pixel of the line of the drop, and one away from it */
static NSTableView *g_table;

static int pixel(CGImageRef image, NSPoint p) {
    size_t stride;
    const unsigned char *bytes = _cr_image_pixels(image, &stride);
    double scale = g_tableWindow.backingScaleFactor;
    const unsigned char *px = bytes + (size_t)(p.y * scale) * stride + (size_t)(p.x * scale) * 4;
    return (px[2] << 16) | (px[1] << 8) | px[0];
}

static void look_at_mark(void) {
    CGImageRef image = _cr_win32_window_render(g_tableWindow);
    NSPoint line = row_point(g_table, 4, 0.0), away = row_point(g_table, 4, 0.5);
    line.x = away.x = 250;
    g_mark[0] = pixel(image, line);
    g_mark[1] = pixel(image, away);
}

static void test_table_drag(void) {
    CRDragRows *owner = [[CRDragRows alloc] init];
    owner->rows = 6;
    NSWindow *window = new_window(300, 200);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    column.width = 200;
    [table addTableColumn:column];
    table.dataSource = owner;
    table.delegate = owner;
    table.allowsMultipleSelection = YES;
    [table registerForDraggedTypes:@[ kTrackType ]];
    [table reloadData];
    scroll.documentView = table;
    [window.contentView addSubview:scroll];
    pump();
    HWND hwnd = _cr_win32_window_hwnd(window);
    memset(&g_loop, 0, sizeof(g_loop));
    g_loop.window = hwnd;
    g_tableWindow = window;
    g_table = table;

    NSMutableIndexSet *two = [NSMutableIndexSet indexSetWithIndex:0];
    [two addIndex:1];
    [table selectRowIndexes:two byExtendingSelection:NO];

    /* a press on one of them keeps both, and both are dragged above row 4 */
    NSPoint from = row_point(table, 1, 0.5), to = row_point(table, 4, 0.1);
    g_loop.over = screen_at(hwnd, to.x, to.y);
    g_loop.during = look_at_mark;
    post_at(hwnd, WM_LBUTTONDOWN, MK_LBUTTON, from.x, from.y);
    post_at(hwnd, WM_MOUSEMOVE, MK_LBUTTON, from.x, from.y + 12);
    pump();
    pump();
    ASSERT_EQ(g_loop.runs, 1);
    ASSERT_TRUE(g_loop.image);
    ASSERT_EQ(owner->acceptedRow, 4);
    ASSERT_EQ(owner->acceptedOperation, NSTableViewDropAbove);
    ASSERT_EQ(owner->dragged.count, 2);
    ASSERT_EQ(owner->dragged[1].intValue, 1);
    ASSERT_EQ(owner->endedCalls, 1);
    ASSERT_EQ(owner->ended, NSDragOperationMove);
    ASSERT_EQ(table.selectedRowIndexes.count, 2);
    ASSERT_TRUE(g_mark[0] != g_mark[1]);
    /* (the mark is gone) */
    look_at_mark();
    ASSERT_EQ(g_mark[0], g_mark[1]);

    /* a click without a drag on one of the two selects it alone, when the button is let go */
    from = row_point(table, 1, 0.5);
    post_at(hwnd, WM_LBUTTONDOWN, MK_LBUTTON, from.x, from.y);
    pump();
    ASSERT_EQ(table.selectedRowIndexes.count, 2);
    post_at(hwnd, WM_LBUTTONUP, 0, from.x, from.y);
    pump();
    ASSERT_EQ(table.selectedRowIndexes.count, 1);
    ASSERT_EQ(table.selectedRow, 1);
    ASSERT_EQ(g_loop.runs, 1);
    [window close];
}

/* --- An outline which drags items to a plain view, with a class which archives a blob of data --- */

static NSString *const kBlobType = @"test.blob";

/* As a program which saves its items as one blob does: it decodes the blob as "an array" (the class it names is not
   the one it archived; the archive has to decode it all the same) */
@interface CRBlobItems : NSObject <NSPasteboardReading, NSPasteboardWriting, NSSecureCoding> {
@public
    NSData *blob;
}
@end

@implementation CRBlobItems
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super init];
    if (self) blob = [coder decodeObjectOfClass:NSArray.class forKey:@"Blob"];
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:blob forKey:@"Blob"]; }
+ (NSArray<NSPasteboardType> *)readableTypesForPasteboard:(NSPasteboard *)board { return @[ kBlobType ]; }
+ (NSPasteboardReadingOptions)readingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)board {
    return NSPasteboardReadingAsKeyedArchive;
}
- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)board { return @[ kBlobType ]; }
- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    return [NSKeyedArchiver archivedDataWithRootObject:self requiringSecureCoding:NO error:nil];
}
@end

@interface CRBlobOutline : NSObject <NSOutlineViewDataSource> {
@public
    NSArray<NSString *> *names;
    NSMutableArray<NSString *> *calls;
}
@end

@implementation CRBlobOutline
- (instancetype)init {
    self = [super init];
    if (self) {
        names = @[ @"Artists", @"Albums", @"Genres" ];
        calls = [NSMutableArray array];
    }
    return self;
}
- (NSInteger)outlineView:(NSOutlineView *)view numberOfChildrenOfItem:(id)item { return item ? 0 : (NSInteger)names.count; }
- (BOOL)outlineView:(NSOutlineView *)view isItemExpandable:(id)item { return NO; }
- (id)outlineView:(NSOutlineView *)view child:(NSInteger)index ofItem:(id)item { return names[(NSUInteger)index]; }
- (id)outlineView:(NSOutlineView *)view objectValueForTableColumn:(NSTableColumn *)column byItem:(id)item { return item; }
- (id<NSPasteboardWriting>)outlineView:(NSOutlineView *)view pasteboardWriterForItem:(id)item {
    [calls addObject:[@"writer " stringByAppendingString:item]];
    CRBlobItems *items = [[CRBlobItems alloc] init];
    items->blob = utf8(item);
    return items;
}
- (void)outlineView:(NSOutlineView *)view draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)point
          operation:(NSDragOperation)operation {
    [calls addObject:[NSString stringWithFormat:@"ended %d", (int)operation]];
}
@end

/* A view which takes the blobs as a program's own list view does: the whole view is the destination */
@interface CRBlobView : NSView {
@public
    NSMutableArray<NSString *> *log, *received;
}
@end

@implementation CRBlobView
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        log = [NSMutableArray array];
        received = [NSMutableArray array];
        [self registerForDraggedTypes:@[ kBlobType ]];
    }
    return self;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    [log addObject:@"entered"];
    return NSDragOperationMove;
}
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender { return NSDragOperationMove; }
- (void)draggingExited:(id<NSDraggingInfo>)sender { [log addObject:@"exited"]; }
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    [log addObject:@"perform"];
    NSPasteboard *board = sender.draggingPasteboard;
    if (![board.types containsObject:kBlobType]) return NO;
    for (CRBlobItems *items in [board readObjectsForClasses:@[ CRBlobItems.class ] options:@{}]) {
        [received addObject:[[NSString alloc] initWithData:items->blob encoding:NSUTF8StringEncoding] ?: @"(no data)"];
    }
    return YES;
}
@end

static void test_outline_drag_to_a_view_of_blobs(void) {
    CRBlobOutline *owner = [[CRBlobOutline alloc] init];
    NSWindow *window = new_window(300, 200);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 150, 200)];
    NSOutlineView *outline = [[NSOutlineView alloc] initWithFrame:NSMakeRect(0, 0, 150, 200)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    column.width = 130;
    [outline addTableColumn:column];
    outline.outlineTableColumn = column;
    outline.dataSource = owner;
    [outline reloadData];
    scroll.documentView = outline;
    CRBlobView *view = [[CRBlobView alloc] initWithFrame:NSMakeRect(150, 0, 150, 200)];
    [window.contentView addSubview:scroll];
    [window.contentView addSubview:view];
    pump();
    HWND hwnd = _cr_win32_window_hwnd(window);
    memset(&g_loop, 0, sizeof(g_loop));
    g_loop.window = hwnd;
    g_loop.over = screen_at(hwnd, 220, 100);

    /* the press on an item and a movement start the drag, the drop on the view brings the items' data */
    int x, y;
    _cr_win32_view_origin(_cr_win32_view([outline _peer]), &x, &y);
    NSRect r = [outline rectOfRow:1];
    double px = x + 30, py = y + r.origin.y + r.size.height / 2;
    post_at(hwnd, WM_LBUTTONDOWN, MK_LBUTTON, px, py);
    post_at(hwnd, WM_MOUSEMOVE, MK_LBUTTON, px, py + 12);
    pump();
    pump();
    ASSERT_EQ(g_loop.runs, 1);
    ASSERT_TRUE(g_loop.image);
    ASSERT_STR_EQ([view->log componentsJoinedByString:@","].UTF8String, "entered,perform");
    ASSERT_EQ(view->received.count, 1);
    ASSERT_STR_EQ(view->received.firstObject.UTF8String, "Albums");
    ASSERT_STR_EQ([owner->calls componentsJoinedByString:@","].UTF8String, "writer Albums,ended 16"); /* move */
    ASSERT_EQ(outline.selectedRow, 1);

    /* a press on another item, a movement of less than the threshold, and a release: a click, no drag */
    [view->log removeAllObjects];
    [owner->calls removeAllObjects];
    [view->received removeAllObjects];
    r = [outline rectOfRow:2];
    py = y + r.origin.y + r.size.height / 2;
    post_at(hwnd, WM_LBUTTONDOWN, MK_LBUTTON, px, py);
    post_at(hwnd, WM_MOUSEMOVE, MK_LBUTTON, px, py + 1);
    post_at(hwnd, WM_LBUTTONUP, 0, px, py + 1);
    pump();
    ASSERT_EQ(g_loop.runs, 1);
    ASSERT_EQ(view->received.count, 0);
    ASSERT_EQ(outline.selectedRow, 2);

    /* the drag of the selected item again, after the click (the selection does not stop it) */
    post_at(hwnd, WM_LBUTTONDOWN, MK_LBUTTON, px, py);
    post_at(hwnd, WM_MOUSEMOVE, MK_LBUTTON, px, py + 12);
    pump();
    pump();
    ASSERT_EQ(g_loop.runs, 2);
    ASSERT_STR_EQ(view->received.firstObject.UTF8String, "Genres");
    [window close];
}

/* A drag near the lower edge of a scroll view scrolls it */
static void test_drag_autoscroll(void) {
    CRDragRows *owner = [[CRDragRows alloc] init];
    owner->rows = 50;
    NSWindow *window = new_window(300, 200);
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    scroll.hasVerticalScroller = YES;
    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, 300, 200)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"name"];
    [table addTableColumn:column];
    table.dataSource = owner;
    table.delegate = owner;
    [table registerForDraggedTypes:@[ kTrackType ]];
    [table reloadData];
    scroll.documentView = table;
    [window.contentView addSubview:scroll];
    pump();
    HWND hwnd = _cr_win32_window_hwnd(window);
    IDropTarget *target = target_of(hwnd);
    [[NSPasteboard pasteboardWithName:@"test.source"] clearContents];
    NSDictionary *item = @{ kTrackType : utf8(@"x") };
    NSData *bytes = _cr_win32_encode_items(@[ item ], NO, NO)[@(_cr_win32_private_format())];
    _CRClipData data = { _cr_win32_private_format(), bytes.bytes, bytes.length };
    IDataObject *object = _cr_ole_data_create(&data, 1);

    DWORD effect = DROPEFFECT_COPY;
    IDropTarget_DragEnter(target, object, MK_LBUTTON, screen_at(hwnd, 50, 195), &effect);
    ASSERT_EQ(effect, DROPEFFECT_COPY);
    int x, before, after;
    _cr_win32_view_origin(_cr_win32_view([table _peer]), &x, &before);
    for (int i = 0; i < 3; i++) {
        Sleep(60);
        effect = DROPEFFECT_COPY;
        IDropTarget_DragOver(target, MK_LBUTTON, screen_at(hwnd, 50, 195), &effect);
    }
    _cr_win32_view_origin(_cr_win32_view([table _peer]), &x, &after);
    ASSERT_EQ(after, before - 36); /* a step each time */
    for (int i = 0; i < 6; i++) {
        Sleep(60);
        effect = DROPEFFECT_COPY;
        IDropTarget_DragOver(target, MK_LBUTTON, screen_at(hwnd, 50, 33), &effect);
    }
    _cr_win32_view_origin(_cr_win32_view([table _peer]), &x, &after);
    ASSERT_TRUE(after >= before); /* and back at the top edge, just below the header */
    IDropTarget_DragLeave(target);
    _cr_ole_data_release(object);
    [window close];
}

void run_win32_dnd_tests(void) {
    [NSApplication sharedApplication];
    _CRDragLoop system = _cr_win32_drag_loop;
    _cr_win32_drag_loop = test_loop;
    RUN_TEST(test_pasteboard_clipboard);
    RUN_TEST(test_pasteboard_of_another_program);
    RUN_TEST(test_pasteboard_private);
    RUN_TEST(test_drop_files);
    RUN_TEST(test_view_without_an_answer_takes_no_drag);
    RUN_TEST(test_drag_session);
    RUN_TEST(test_table_drag);
    RUN_TEST(test_outline_drag_to_a_view_of_blobs);
    RUN_TEST(test_drag_autoscroll);
    _cr_win32_drag_loop = system;
}

#endif /* _WIN32 */
