/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Tab views and text views, what the program sees of them: the same tests run on every backend (suite "tabstext",
 * --suite=tabstext; part of the Windows test program too). The tab view: the selection and the delegate's calls in
 * AppKit's order, the pages as subviews, the geometry of the page, the styles, a tab chosen by the user. The text
 * view: the string, the text storage and its attributes, selection in UTF-16 indexes, scrolling like a log, the Edit
 * menu, undo, find, a text view in a page of a tab view. What only one toolkit can look at (the widget tree, the
 * native control's messages) is in the tests of that backend (test_win32_tabs_text.m, test_appkit.m).
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#ifdef _WIN32
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#import "gtk_test_helpers.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#include "render_view.h"
#endif

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(50);
#else
    for (int i = 0; i < 80; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

/* A toolkit which lays out and scrolls in its own time (animated scrolling, layout on a frame): up to two seconds */
static void settle(BOOL (^done)(void)) {
    for (int i = 0; i < 40 && !done(); i++) pump();
}

static NSWindow *new_window(int width, int height) {
    return [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                       styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                         backing:NSBackingStoreBuffered
                                           defer:NO];
}

/* --- Tab view --- */

@interface TTRecorder : NSObject <NSTabViewDelegate> {
@public
    NSMutableString *log;
    BOOL veto;
}
@end

@implementation TTRecorder
- (BOOL)tabView:(NSTabView *)tabView shouldSelectTabViewItem:(NSTabViewItem *)item {
    [log appendString:[NSString stringWithFormat:@"should %@;", item.label]];
    return !veto;
}
- (void)tabView:(NSTabView *)tabView willSelectTabViewItem:(NSTabViewItem *)item {
    [log appendString:[NSString stringWithFormat:@"will %@;", item.label]];
}
- (void)tabView:(NSTabView *)tabView didSelectTabViewItem:(NSTabViewItem *)item {
    [log appendString:[NSString stringWithFormat:@"did %@;", item.label]];
}
- (void)tabViewDidChangeNumberOfTabViewItems:(NSTabView *)tabView {
    [log appendString:[NSString stringWithFormat:@"count %d;", (int)tabView.numberOfTabViewItems]];
}
@end

static NSTabViewItem *tab_item(NSString *label) {
    NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:label];
    item.label = label;
    item.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 100, 50)];
    return item;
}

#define ASSERT_LOG(recorder, expected) do { \
    ASSERT_STR_EQ((recorder)->log.UTF8String, expected); \
    [(recorder)->log setString:@""]; \
} while (0)

static void test_tab_delegate_and_selection(void) {
    [NSApplication sharedApplication];
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    TTRecorder *d = [[TTRecorder alloc] init];
    d->log = [NSMutableString string];
    tabs.delegate = d;
    ASSERT_TRUE(tabs.selectedTabViewItem == nil);
    NSTabViewItem *a = tab_item(@"A"), *b = tab_item(@"B"), *c = tab_item(@"C");
    [tabs addTabViewItem:a];
    ASSERT_LOG(d, "should A;will A;did A;count 1;");
    [tabs addTabViewItem:b];
    [tabs addTabViewItem:c];
    ASSERT_LOG(d, "count 2;count 3;");
    ASSERT_TRUE(a.tabView == tabs && tabs.selectedTabViewItem == a);
    [tabs selectTabViewItem:b];
    ASSERT_LOG(d, "should B;will B;did B;");
    [tabs selectTabViewItem:b];
    ASSERT_LOG(d, "");
    d->veto = YES;
    [tabs selectTabViewItemAtIndex:2];
    ASSERT_LOG(d, "should C;");
    ASSERT_TRUE(tabs.selectedTabViewItem == b);
    d->veto = NO;
    /* the one before takes the selection of a removed item, the one after the first */
    [tabs removeTabViewItem:b];
    ASSERT_LOG(d, "should A;will A;did A;count 2;");
    ASSERT_TRUE(tabs.selectedTabViewItem == a && b.tabView == nil && b.view.superview == nil);
    [tabs removeTabViewItem:a];
    ASSERT_LOG(d, "should C;will C;did C;count 1;");
    [tabs insertTabViewItem:a atIndex:0];
    ASSERT_LOG(d, "count 2;");
    ASSERT_TRUE(tabs.selectedTabViewItem == c);
    ASSERT_EQ([tabs indexOfTabViewItem:c], 1);
    ASSERT_EQ([tabs indexOfTabViewItemWithIdentifier:@"A"], 0);
    tabs.tabViewItems = @[];
    ASSERT_TRUE(tabs.selectedTabViewItem == nil && c.view.superview == nil);
}

/* An item has a view of its own before one is set (AppKit does that): code adds the page's content to it. With no view
   such a content went nowhere, a click in the page reached the tab view itself. Pages are switched fast with a delegate. */
static void test_tab_item_default_view_hit_and_rapid_switch(void) {
    [NSApplication sharedApplication];
    NSWindow *window = new_window(500, 400);
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)];
    window.contentView = container;
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    tabs.tabPosition = NSTabPositionNone;
    tabs.tabViewBorderType = NSTabViewBorderTypeNone;
    TTRecorder *d = [[TTRecorder alloc] init];
    d->log = [NSMutableString string];
    tabs.delegate = d;
    [container addSubview:tabs];
    NSMutableArray<NSView *> *contents = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        NSTabViewItem *item = [[NSTabViewItem alloc] init];
        item.label = [NSString stringWithFormat:@"T%d", i];
        ASSERT_TRUE(item.view != nil);
        NSView *content = [[NSView alloc] initWithFrame:NSZeroRect];
        content.translatesAutoresizingMaskIntoConstraints = NO;
        [item.view addSubview:content];
        [item.view.leadingAnchor constraintEqualToAnchor:content.leadingAnchor].active = YES;
        [item.view.trailingAnchor constraintEqualToAnchor:content.trailingAnchor].active = YES;
        [item.view.topAnchor constraintEqualToAnchor:content.topAnchor].active = YES;
        [item.view.bottomAnchor constraintEqualToAnchor:content.bottomAnchor].active = YES;
        [contents addObject:content];
        [tabs addTabViewItem:item];
    }
    [window makeKeyAndOrderFront:nil];
    [container layoutSubtreeIfNeeded];
    pump();
    for (int round = 0; round < 40; round++) {
        NSInteger index = (round * 7) % 3;
        [tabs selectTabViewItemAtIndex:index];
        NSTabViewItem *selected = tabs.selectedTabViewItem;
        ASSERT_EQ([tabs indexOfTabViewItem:selected], index);
        if (round % 5 == 0) pump();
    }
    pump();
    NSInteger last = [tabs indexOfTabViewItem:tabs.selectedTabViewItem];
    NSView *hit = [tabs hitTest:[tabs convertPoint:NSMakePoint(200, 150) fromView:container]];
    ASSERT_TRUE(hit == contents[(NSUInteger)last]);
    ASSERT_TRUE(hit.superview == tabs.selectedTabViewItem.view);
    [window orderOut:nil];
}

static void test_tab_pages_and_geometry(void) {
    [NSApplication sharedApplication];
    NSWindow *window = new_window(500, 400);
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(20, 20, 400, 300)];
    NSTabViewItem *a = tab_item(@"General"), *b = tab_item(@"Other & more");
    [tabs addTabViewItem:a];
    [tabs addTabViewItem:b];
    [window.contentView addSubview:tabs];
    [window makeKeyAndOrderFront:nil];
    pump();
    /* the page fills what is left of the view below the tab strip, inside the border */
    NSRect content = tabs.contentRect;
    ASSERT_TRUE(content.origin.y > 15 && content.origin.y < 60);
    ASSERT_TRUE(content.origin.x >= 0 && content.origin.x < 20);
    ASSERT_TRUE(content.size.width > 340 && content.size.width <= 400);
    ASSERT_TRUE(content.size.height > 200 && content.size.height < 300);
    ASSERT_TRUE(NSEqualRects(a.view.frame, content));
    NSRect inTabs = [a.view convertRect:a.view.bounds toView:tabs];
    ASSERT_TRUE(NSEqualRects(inTabs, content));
    ASSERT_TRUE(a.view.superview == tabs && a.view.window == window);
    ASSERT_TRUE(b.view.superview == nil && b.view.window == nil);
    ASSERT_EQ(tabs.subviews.count, 1);
    b.label = @"Second";
    ASSERT_STR_EQ(b.label.UTF8String, "Second");

    /* the other page takes the place of the first */
    [tabs selectTabViewItem:b];
    pump();
    ASSERT_TRUE(b.view.superview == tabs && b.view.window == window && a.view.window == nil);
    ASSERT_TRUE(NSEqualRects(b.view.frame, tabs.contentRect));
    ASSERT_EQ(tabs.subviews.count, 1);
    [tabs selectTabViewItem:a];

    /* no tabs and no border: the page has the whole view */
    tabs.tabPosition = NSTabPositionNone;
    tabs.tabViewBorderType = NSTabViewBorderTypeNone;
    settle(^BOOL {
#ifdef _WIN32
        return NSEqualRects(a.view.frame, NSMakeRect(0, 0, 400, 300));
#else
        return a.view.frame.size.height > 280 && NSEqualRects(a.view.frame, tabs.contentRect);
#endif
    });
    ASSERT_EQ(tabs.tabViewType, NSNoTabsNoBorder);
#ifdef _WIN32
    ASSERT_TRUE(NSEqualRects(tabs.contentRect, NSMakeRect(0, 0, 400, 300)));
    ASSERT_TRUE(NSEqualRects(a.view.frame, NSMakeRect(0, 0, 400, 300)));
#else
    /* GTK's notebook keeps a few points of its own around the page */
    content = tabs.contentRect;
    ASSERT_TRUE(content.origin.x < 8 && content.origin.y < 8 && content.size.width > 380 && content.size.height > 280);
    ASSERT_TRUE(NSEqualRects(a.view.frame, content));
#endif
#ifndef _WIN32
    /* and with tabs again, at the bottom: the strip is under the page (the Win32 control has its tabs at the top) */
    tabs.tabPosition = NSTabPositionBottom;
    tabs.tabViewBorderType = NSTabViewBorderTypeBezel;
    pump();
    ASSERT_EQ(tabs.tabViewType, NSBottomTabsBezelBorder);
    content = tabs.contentRect;
    ASSERT_TRUE(content.origin.y < 15 && content.size.height < 290 && content.size.height > 200);
    ASSERT_TRUE(NSEqualRects(a.view.frame, content));
    ASSERT_TRUE([tabs tabViewItemAtPoint:NSMakePoint(30, 290)] == a);
    ASSERT_TRUE([tabs tabViewItemAtPoint:NSMakePoint(30, 10)] == nil);
#endif
    [window close];
}

static void test_tab_item_at_point(void) {
    [NSApplication sharedApplication];
    NSWindow *window = new_window(500, 400);
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
    NSTabViewItem *a = tab_item(@"First"), *b = tab_item(@"Second");
    [tabs addTabViewItem:a];
    [tabs addTabViewItem:b];
    [window.contentView addSubview:tabs];
    [window makeKeyAndOrderFront:nil];
    pump();
    /* along the strip: nothing, the first tab, the second tab, nothing; the page is not a tab */
    int state = 0, changes = 0;
    for (int x = 0; x < 400; x += 2) {
        NSTabViewItem *at = [tabs tabViewItemAtPoint:NSMakePoint(x, 12)];
        int now = at == a ? 1 : at == b ? 2 : 0;
        if (now != state) {
            changes++;
            ASSERT_TRUE(now == state + 1 || now == 0);
            state = now;
        }
    }
    ASSERT_TRUE(changes >= 3 && state == 0);
    ASSERT_TRUE([tabs tabViewItemAtPoint:NSMakePoint(200, 150)] == nil);
    [window close];
}

static void test_tab_size_follows_page(void) {
#ifndef _WIN32
    /* GtkNotebook is as large as its largest page, whichever is shown, and keeps the size when the page changes: the
       window of a program does not change its size with the tab. Not changed on GTK. */
    SKIP_TEST("GTK: a notebook measures all of its pages");
#endif
    [NSApplication sharedApplication];
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSZeroRect];
    NSTabViewItem *a = tab_item(@"A"), *b = tab_item(@"B");
    NSView *wide = [[NSView alloc] initWithFrame:NSZeroRect];
    wide.translatesAutoresizingMaskIntoConstraints = NO;
    [b.view addSubview:wide];
    [NSLayoutConstraint activateConstraints:@[
        [wide.widthAnchor constraintEqualToConstant:600],
        [wide.heightAnchor constraintEqualToConstant:100],
        [wide.leadingAnchor constraintEqualToAnchor:b.view.leadingAnchor],
        [wide.trailingAnchor constraintEqualToAnchor:b.view.trailingAnchor],
        [wide.topAnchor constraintEqualToAnchor:b.view.topAnchor],
        [wide.bottomAnchor constraintEqualToAnchor:b.view.bottomAnchor],
    ]];
    [tabs addTabViewItem:a];
    [tabs addTabViewItem:b];
    ASSERT_TRUE(tabs.minimumSize.width < 200);
    [tabs selectTabViewItem:b];
    /* the page and its border and tab strip */
    ASSERT_TRUE(tabs.minimumSize.width >= 600 && tabs.minimumSize.width < 660);
    ASSERT_TRUE(tabs.minimumSize.height >= 100 + 15 && tabs.minimumSize.height < 200);
}

/* A tab chosen by the user: what the toolkit does is made to the control, and the item is chosen as by the program */
#ifndef _WIN32
static void user_picks(NSTabView *tabs, NSInteger index) {
    gtk_notebook_set_current_page(GTK_NOTEBOOK([tabs _gtkWidget]), (gint)index);
    pump();
}
static NSInteger shown_page(NSTabView *tabs) {
    return gtk_notebook_get_current_page(GTK_NOTEBOOK([tabs _gtkWidget]));
}
#endif

static void test_tab_user_picks(void) {
#ifdef _WIN32
    SKIP_TEST("the Win32 tab control is operated with messages: test_win32_tabs_text.m");
#else
    [NSApplication sharedApplication];
    NSWindow *window = new_window(500, 400);
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(20, 20, 400, 300)];
    TTRecorder *d = [[TTRecorder alloc] init];
    d->log = [NSMutableString string];
    NSTabViewItem *a = tab_item(@"First"), *b = tab_item(@"Second");
    NSButton *inPage = [NSButton buttonWithTitle:@"In page" target:nil action:NULL];
    inPage.frame = NSMakeRect(10, 10, 100, 32);
    [b.view addSubview:inPage];
    [tabs addTabViewItem:a];
    [tabs addTabViewItem:b];
    tabs.delegate = d;
    [window.contentView addSubview:tabs];
    [window makeKeyAndOrderFront:nil];
    pump();
    user_picks(tabs, 1);
    ASSERT_LOG(d, "should Second;will Second;did Second;");
    ASSERT_TRUE(tabs.selectedTabViewItem == b && inPage.window == window);
    /* a vetoed pick: the control goes back to the selected tab */
    d->veto = YES;
    user_picks(tabs, 0);
    ASSERT_LOG(d, "should First;");
    ASSERT_TRUE(tabs.selectedTabViewItem == b);
    ASSERT_EQ(shown_page(tabs), 1);
    d->veto = NO;
    user_picks(tabs, 0);
    ASSERT_LOG(d, "should First;will First;did First;");
    ASSERT_TRUE(tabs.selectedTabViewItem == a && inPage.window == nil);
    [window close];
#endif
}

/* --- Text view --- */

static NSDictionary *attributes_of(CGFloat size, BOOL bold, NSColor *color) {
    return @{
        NSFontAttributeName : bold ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size],
        NSForegroundColorAttributeName : color,
    };
}

static NSAttributedString *attributed(NSString *string, NSDictionary *attributes) {
    return [[NSAttributedString alloc] initWithString:string attributes:attributes];
}

/* What the widget shows of the text at an index (in UTF-16 units of the string): size, bold, red, green, blue of the
   colour (0-255), alignment (0 left, 1 center, 2 right); NO if the toolkit has no way to tell */
typedef struct {
    double size;
    BOOL bold;
    int red, green, blue;
} TTLook;

#ifndef _WIN32
/* The characters of the string before the index of its UTF-8 (the indexes of NSString here are bytes) */
static NSInteger char_offset(NSString *s, NSUInteger index) {
    const unsigned char *p = (const unsigned char *)s.UTF8String;
    NSInteger n = 0;
    for (NSUInteger i = 0; i < index && p[i]; i++) n += (p[i] & 0xC0) != 0x80;
    return n;
}

static BOOL look_at(NSTextView *view, NSUInteger index, TTLook *look) {
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW([view _gtkWidget]));
    GtkTextIter it;
    gtk_text_buffer_get_iter_at_offset(buf, &it, (int)char_offset(view.string, index));
    /* what the tags at the place make of the text: from the lowest priority up, the last one which sets a thing wins */
    GSList *tags = gtk_text_iter_get_tags(&it);
    memset(look, 0, sizeof(*look));
    look->size = -1;
    for (GSList *l = tags; l; l = l->next) {
        GtkTextTag *tag = l->data;
        PangoFontDescription *desc = NULL;
        g_object_get(tag, "font-desc", &desc, NULL);
        if (desc && (pango_font_description_get_set_fields(desc) & PANGO_FONT_MASK_SIZE)) {
            look->size = (double)pango_font_description_get_size(desc) / PANGO_SCALE;
            look->bold = pango_font_description_get_weight(desc) >= PANGO_WEIGHT_BOLD;
        }
        if (desc) pango_font_description_free(desc);
        gboolean set = FALSE;
        g_object_get(tag, "foreground-set", &set, NULL);
        if (set) {
            GdkRGBA *rgba = NULL;
            g_object_get(tag, "foreground-rgba", &rgba, NULL);
            look->red = (int)(rgba->red * 255 + 0.5);
            look->green = (int)(rgba->green * 255 + 0.5);
            look->blue = (int)(rgba->blue * 255 + 0.5);
            gdk_rgba_free(rgba);
        }
    }
    g_slist_free(tags);
    return YES;
}

static int alignment_at(NSTextView *view, NSUInteger index) {
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW([view _gtkWidget]));
    GtkTextIter it;
    gtk_text_buffer_get_iter_at_offset(buf, &it, (int)char_offset(view.string, index));
    GSList *tags = gtk_text_iter_get_tags(&it);
    int alignment = 0;
    for (GSList *l = tags; l; l = l->next) {
        gboolean set = FALSE;
        g_object_get(l->data, "justification-set", &set, NULL);
        if (!set) continue;
        GtkJustification j;
        g_object_get(l->data, "justification", &j, NULL);
        alignment = j == GTK_JUSTIFY_CENTER ? 1 : j == GTK_JUSTIFY_RIGHT ? 2 : 0;
    }
    g_slist_free(tags);
    return alignment;
}
#endif

static void test_text_strings_and_attributes(void) {
    [NSApplication sharedApplication];
    NSScrollView *scroll = [NSTextView scrollableTextView];
    NSTextView *view = scroll.documentView;
    ASSERT_STR_EQ(view.string.UTF8String, "");
    ASSERT_TRUE(view.editable && view.selectable && view.font.pointSize == 12);
    /* the program's line breaks stay */
    view.string = @"one\r\ntwo";
    ASSERT_STR_EQ(view.string.UTF8String, "one\r\ntwo");
    ASSERT_EQ(view.selectedRange.location, 8);
    ASSERT_STR_EQ(view.textStorage.string.UTF8String, "one\r\ntwo");

    NSColor *red = [NSColor colorWithRed:1 green:0 blue:0 alpha:1];
    NSColor *blue = [NSColor colorWithRed:0 green:0 blue:1 alpha:1];
    view.textStorage.attributedString = attributed(@"", attributes_of(12, NO, red));
    [view.textStorage appendAttributedString:attributed(@"Head\n", attributes_of(16, YES, red))];
    [view.textStorage appendAttributedString:attributed(@"body", attributes_of(12, NO, blue))];
    ASSERT_STR_EQ(view.string.UTF8String, "Head\nbody");
    NSRange range;
    NSFont *font = [view.textStorage attributesAtIndex:6 effectiveRange:&range][NSFontAttributeName];
    ASSERT_TRUE(font.pointSize == 12 && range.location == 5 && range.length == 4);
#ifndef _WIN32
    TTLook head, body;
    ASSERT_TRUE(look_at(view, 0, &head) && look_at(view, 6, &body));
    ASSERT_EQ(head.size, 16);
    ASSERT_TRUE(head.bold && head.red == 255 && head.blue == 0);
    ASSERT_EQ(body.size, 12);
    ASSERT_TRUE(!body.bold && body.red == 0 && body.blue == 255);

    /* a colour set later is that of all the text, and the rest stays */
    view.textColor = blue;
    ASSERT_TRUE(look_at(view, 0, &head));
    ASSERT_EQ(head.blue, 255);
    ASSERT_EQ(head.red, 0);
    ASSERT_EQ(head.size, 16);
#endif

    /* a centred paragraph */
    NSMutableParagraphStyle *centred = [[NSMutableParagraphStyle alloc] init];
    centred.alignment = NSTextAlignmentCenter;
    NSMutableAttributedString *lyrics = [[NSMutableAttributedString alloc] initWithString:@""];
    [lyrics appendAttributedString:attributed(@"Title\n", @{
        NSFontAttributeName : [NSFont boldSystemFontOfSize:16], NSParagraphStyleAttributeName : centred
    })];
    [lyrics appendAttributedString:attributed(@"line", @{ NSParagraphStyleAttributeName : centred })];
    [view.textStorage setAttributedString:lyrics];
    ASSERT_STR_EQ(view.textStorage.string.UTF8String, "Title\nline");
#ifndef _WIN32
    ASSERT_EQ(alignment_at(view, 8), 1);
    ASSERT_EQ(alignment_at(view, 1), 1);
#endif
}

/* The text view's own font, colour and background reach what is shown */
static void test_text_font_and_colour_of_the_view(void) {
#ifdef _WIN32
    SKIP_TEST("Win32: test_win32_tabs_text.m, the control's format");
#else
    [NSApplication sharedApplication];
    NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    NSColor *green = [NSColor colorWithRed:0 green:1 blue:0 alpha:1];
    NSWindow *window = new_window(300, 200);
    [window.contentView addSubview:view];
    [window makeKeyAndOrderFront:nil];
    view.font = [NSFont systemFontOfSize:20];
    view.textColor = green;
    view.string = @"abc";
    pump();
    /* text without attributes of its own is shown with the view's font and colour */
    GtkWidget *w = [view _gtkWidget];
    PangoFontDescription *desc = pango_font_description_copy(pango_context_get_font_description(gtk_widget_get_pango_context(w)));
    double px = (double)pango_font_description_get_size(desc) / PANGO_SCALE *
                (pango_font_description_get_size_is_absolute(desc) ? 1 : 96.0 / 72);
    ASSERT_DOUBLE_EQ(px, 20, 0.5);
    pango_font_description_free(desc);
    TTLook look;
    ASSERT_TRUE(look_at(view, 1, &look));
    ASSERT_EQ(look.size, -1); /* no tag: the view's own */
    /* text with attributes of its own keeps them; a font set later is that of all the text */
    [view.textStorage appendAttributedString:attributed(@"d", attributes_of(30, YES, green))];
    ASSERT_TRUE(look_at(view, 3, &look));
    ASSERT_EQ(look.size, 30);
    view.font = [NSFont systemFontOfSize:14];
    ASSERT_TRUE(look_at(view, 3, &look));
    ASSERT_EQ(look.size, 14);
    [window close];
#endif
}

static void test_text_selection_indexes(void) {
    [NSApplication sharedApplication];
    NSTextView *view = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 200, 100)];
    /* the indexes are those of the UTF-16 units of the string (the emoji is two of them, two code points would be one) */
    view.string = @"\u00e9\r\n\U0001F3B5x";
    view.selectedRange = NSMakeRange(3, 2);
    ASSERT_EQ(view.selectedRange.location, 3);
    ASSERT_EQ(view.selectedRange.length, 2);
    view.selectedRange = NSMakeRange(5, 1);
    ASSERT_EQ(view.selectedRange.location, 5);
    ASSERT_EQ(view.selectedRange.length, 1);
    /* a selection stays where it is when text comes, an insertion point at the end moves along */
    [view.textStorage appendAttributedString:attributed(@"yz", nil)];
    ASSERT_EQ(view.selectedRange.location, 5);
    ASSERT_EQ(view.selectedRange.length, 1);
    view.selectedRange = NSMakeRange(view.string.length, 0);
    [view.textStorage appendAttributedString:attributed(@"!", nil)];
    ASSERT_EQ(view.selectedRange.location, view.string.length);
#ifndef _WIN32
    /* the widget is where the string says (the characters are code points there) */
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW([view _gtkWidget]));
    GtkTextIter a, b;
    view.selectedRange = NSMakeRange(5, 1);
    ASSERT_TRUE(gtk_text_buffer_get_selection_bounds(buf, &a, &b));
    ASSERT_EQ(gtk_text_iter_get_offset(&a), 4);
    ASSERT_EQ(gtk_text_iter_get_offset(&b), 5);
#endif
}

static BOOL at_end(NSScrollView *scroll) {
    NSRect visible = scroll.contentView.documentVisibleRect;
    NSTextView *view = scroll.documentView;
    return visible.origin.y + visible.size.height >= view.frame.size.height - 1;
}

static void test_text_scrolls_as_a_log(void) {
    [NSApplication sharedApplication];
    NSWindow *window = new_window(400, 200);
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(0, 0, 400, 200);
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    NSTextView *view = scroll.documentView;
    view.editable = NO;
    [window.contentView addSubview:scroll];
    /* before there is a size: kept for later */
    for (int i = 0; i < 100; i++) {
        [view.textStorage appendAttributedString:attributed([NSString stringWithFormat:@"line %d\n", i], nil)];
    }
    [view scrollRangeToVisible:NSMakeRange(view.string.length, 0)];
    [window makeKeyAndOrderFront:nil];
    pump();
    NSRect visible = scroll.contentView.documentVisibleRect;
    ASSERT_TRUE(view.frame.size.height > 1000);
    ASSERT_TRUE(visible.size.height > 150 && visible.size.height <= 200);
    ASSERT_TRUE(at_end(scroll));
    CGFloat before = view.frame.size.height;
    [view.textStorage appendAttributedString:attributed(@"a\nb\nc\nd\ne\nf\n", nil)];
    pump();
    ASSERT_TRUE(view.frame.size.height > before);
    /* the program follows the end */
    ASSERT_TRUE(!at_end(scroll));
    [view scrollRangeToVisible:NSMakeRange(view.string.length, 0)];
    settle(^{ return at_end(scroll); });
    ASSERT_TRUE(at_end(scroll));
    [view scrollRangeToVisible:NSMakeRange(0, 0)];
    settle(^BOOL { return scroll.contentView.documentVisibleRect.origin.y < 1; });
    ASSERT_DOUBLE_EQ(scroll.contentView.documentVisibleRect.origin.y, 0, 1);
    [view.textStorage appendAttributedString:attributed(@"more\n", nil)];
    pump();
    ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 0, 1);
    ASSERT_TRUE(!at_end(scroll));
    [view.textStorage setAttributedString:attributed(@"", nil)];
    settle(^{ return at_end(scroll); });
    ASSERT_TRUE(at_end(scroll));
    ASSERT_DOUBLE_EQ(view.frame.size.height, scroll.contentView.documentVisibleRect.size.height, 1);
    [window close];
}

/* A message of a log: the program goes on to the end when the end showed before it. Did it? */
static BOOL log_message(NSScrollView *scroll) {
    NSTextView *view = scroll.documentView;
    BOOL follow = at_end(scroll);
    NSString *message = @"a message which is so long that it is wrapped, and which takes two lines of the log window\n";
    [view.textStorage appendAttributedString:attributed(message, nil)];
    if (follow) [view scrollRangeToVisible:NSMakeRange(view.string.length, 0)];
    return follow;
}

/* Messages which come one after another, some before the toolkit has laid out the one before */
static void test_text_log_follows_messages_in_a_row(void) {
    [NSApplication sharedApplication];
    NSWindow *window = new_window(480, 270);
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(0, 0, 480, 232);
    NSTextView *view = scroll.documentView;
    view.editable = NO;
    [window.contentView addSubview:scroll];
    for (int i = 0; i < 60; i++) {
        [view.textStorage appendAttributedString:attributed([NSString stringWithFormat:@"line %d\n", i], nil)];
    }
    [view scrollRangeToVisible:NSMakeRange(view.string.length, 0)];
    [window makeKeyAndOrderFront:nil];
    pump();
    settle(^{ return at_end(scroll); });
    ASSERT_TRUE(at_end(scroll));
    /* how long the loop runs between two messages, in milliseconds */
    const int gaps[] = { 0, 1, 3, 5, 8, 12 };
    int missed = 0;
    for (size_t g = 0; g < sizeof(gaps) / sizeof(*gaps); g++) {
        for (int i = 0; i < 3; i++) {
            if (!log_message(scroll)) missed++;
#ifdef _WIN32
            if (gaps[g]) _CRPlatformPumpMainLoop((unsigned int)gaps[g]);
#else
            for (int ms = 0; ms < gaps[g]; ms++) {
                while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
                g_usleep(1000);
            }
#endif
        }
        pump();
    }
    ASSERT_EQ(missed, 0);
    ASSERT_TRUE(at_end(scroll));
#ifndef _WIN32
    /* the widget is there too */
    GtkAdjustment *adj = gtk_scrollable_get_vadjustment(GTK_SCROLLABLE([view _gtkWidget]));
    ASSERT_DOUBLE_EQ(gtk_adjustment_get_value(adj) + gtk_adjustment_get_page_size(adj), gtk_adjustment_get_upper(adj), 1);

    /* the user scrolls up while the view still goes to the end */
    ASSERT_TRUE(log_message(scroll));
    for (int i = 0; i < 100 && gtk_adjustment_get_value(adj) + gtk_adjustment_get_page_size(adj) <
         gtk_adjustment_get_upper(adj); i++) {
        g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
    while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
    g_usleep(20000);
    while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
    gtk_adjustment_set_value(adj, 100);
    ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 100, 1);
    ASSERT_TRUE(!log_message(scroll));
    pump();
    ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 100, 1);
#endif
    /* away from the end it stays where it is */
    [view scrollRangeToVisible:NSMakeRange(0, 0)];
    ASSERT_TRUE(!log_message(scroll));
    ASSERT_TRUE(!log_message(scroll));
    pump();
    ASSERT_DOUBLE_EQ(scroll.documentVisibleRect.origin.y, 0, 1);
    [window close];
}

@interface NSTextView (TTValidation)
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem;
@end

static void test_text_menu_actions(void) {
    [NSApplication sharedApplication];
    NSWindow *window = new_window(300, 200);
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(0, 0, 300, 200);
    NSTextView *view = scroll.documentView;
    [window.contentView addSubview:scroll];
    [window makeKeyAndOrderFront:nil];
    ASSERT_TRUE([window makeFirstResponder:view]);
    pump();
    NSMenuItem *all = [[NSMenuItem alloc] initWithTitle:@"All" action:@selector(selectAll:) keyEquivalent:@""];
    NSMenuItem *cut = [[NSMenuItem alloc] initWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@""];
    NSMenuItem *copy = [[NSMenuItem alloc] initWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@""];
    view.string = @"xyz";
    view.selectedRange = NSMakeRange(3, 0);
    ASSERT_TRUE([view validateMenuItem:all] && ![view validateMenuItem:cut] && ![view validateMenuItem:copy]);
    [view selectAll:nil];
    ASSERT_EQ(view.selectedRange.length, 3);
    ASSERT_TRUE([view validateMenuItem:cut] && [view validateMenuItem:copy]);
    [view delete:nil];
    ASSERT_STR_EQ(view.string.UTF8String, "");

    /* read only: the text stays, it can be selected and copied */
    view.string = @"fixed";
    view.editable = NO;
    ASSERT_TRUE(view.selectable);
    [view selectAll:nil];
    ASSERT_TRUE([view validateMenuItem:copy] && ![view validateMenuItem:cut]);
    [view delete:nil];
    ASSERT_STR_EQ(view.string.UTF8String, "fixed");
    /* not selectable either: nothing to select */
    view.selectable = NO;
    ASSERT_TRUE(!view.editable);
    [window close];
}

static void test_text_undo(void) {
#ifdef _WIN32
    SKIP_TEST("Win32: typing is posted to the control, test_win32_tabs_text.m");
#else
    [NSApplication sharedApplication];
    NSWindow *window = new_window(300, 200);
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(0, 0, 300, 200);
    NSTextView *view = scroll.documentView;
    [window.contentView addSubview:scroll];
    [window makeKeyAndOrderFront:nil];
    view.string = @"a";
    [window makeFirstResponder:view];
    pump();
    NSMenuItem *undo = [[NSMenuItem alloc] initWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@""];
    NSMenuItem *redo = [[NSMenuItem alloc] initWithTitle:@"Redo" action:@selector(redo:) keyEquivalent:@""];
    if (![view respondsToSelector:@selector(undo:)]) SKIP_TEST("this backend's text view has no undo");
    /* undo is only there when the view allows it */
    ASSERT_TRUE(![view validateMenuItem:undo]);
    view.allowsUndo = YES;
    ASSERT_TRUE(![view validateMenuItem:undo]); /* nothing typed yet */
    view.selectedRange = NSMakeRange(1, 0);
    /* typing as the user does: the widget's own insertion */
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW([view _gtkWidget]));
    gtk_text_buffer_insert_interactive_at_cursor(buf, "bc", -1, TRUE);
    pump();
    ASSERT_STR_EQ(view.string.UTF8String, "abc");
    ASSERT_TRUE([view validateMenuItem:undo]);
    [view performSelector:@selector(undo:) withObject:nil];
    ASSERT_STR_EQ(view.string.UTF8String, "a");
    ASSERT_TRUE([view validateMenuItem:redo]);
    [view performSelector:@selector(redo:) withObject:nil];
    ASSERT_STR_EQ(view.string.UTF8String, "abc");
    /* the keys: Control+Z undoes, Control+Shift+Z and Control+Y redo (AppKit's Command+Z, Command+Shift+Z) */
    GtkWidget *win = [window _gtkWindowWidget];
    ASSERT_TRUE(_cr_gtk_test_window_key(win, GDK_KEY_z, 52, GDK_CONTROL_MASK));
    pump();
    ASSERT_STR_EQ(view.string.UTF8String, "a");
    ASSERT_TRUE(_cr_gtk_test_window_key(win, GDK_KEY_Z, 52, GDK_CONTROL_MASK | GDK_SHIFT_MASK));
    pump();
    ASSERT_STR_EQ(view.string.UTF8String, "abc");
    ASSERT_TRUE(_cr_gtk_test_window_key(win, GDK_KEY_z, 52, GDK_CONTROL_MASK));
    pump();
    ASSERT_TRUE(_cr_gtk_test_window_key(win, GDK_KEY_y, 29, GDK_CONTROL_MASK));
    pump();
    ASSERT_STR_EQ(view.string.UTF8String, "abc");
    [window close];
#endif
}

static void test_text_find(void) {
    [NSApplication sharedApplication];
    NSWindow *window = new_window(300, 200);
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(0, 0, 300, 200);
    NSTextView *view = scroll.documentView;
    view.usesFindPanel = YES;
    [window.contentView addSubview:scroll];
    [window makeKeyAndOrderFront:nil];
    view.string = @"one two One two";
    pump();
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Find"
                                                  action:@selector(performFindPanelAction:)
                                           keyEquivalent:@""];
    view.selectedRange = NSMakeRange(0, 3);
    item.tag = 7; /* use the selection */
    [view performFindPanelAction:item];
    item.tag = 2; /* next */
    [view performFindPanelAction:item];
    ASSERT_EQ(view.selectedRange.location, 8);
    [view performFindPanelAction:item]; /* wraps around */
    ASSERT_EQ(view.selectedRange.location, 0);
    item.tag = 3; /* previous */
    [view performFindPanelAction:item];
    ASSERT_EQ(view.selectedRange.location, 8);
    [window close];
}

static void test_text_in_tab_page(void) {
    [NSApplication sharedApplication];
    NSWindow *window = new_window(500, 400);
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 500, 400)];
    NSTabViewItem *a = tab_item(@"Info"), *b = tab_item(@"License");
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.borderType = NSBezelBorder;
    scroll.frame = NSMakeRect(8, 8, 300, 150);
    NSTextView *view = scroll.documentView;
    view.editable = NO;
    [b.view addSubview:scroll];
    [tabs addTabViewItem:a];
    [tabs addTabViewItem:b];
    view.string = @"text of the page";
    [window.contentView addSubview:tabs];
    [window makeKeyAndOrderFront:nil];
    pump();
    ASSERT_TRUE(view.window == nil);
    [tabs selectTabViewItem:b];
    pump();
    ASSERT_TRUE(view.window == window);
    ASSERT_STR_EQ(view.string.UTF8String, "text of the page");
    NSRect r = [scroll convertRect:scroll.bounds toView:nil];
    ASSERT_DOUBLE_EQ(r.size.width, 300, 3);
    [tabs selectTabViewItem:a];
    pump();
    ASSERT_TRUE(view.window == nil);
    [window close];
}

#ifndef _WIN32
/* CR_TEST_SHOTS (a folder): tabstext.png, a tab view with a page of text in two fonts and colours, is written there */
static void test_picture_of_a_tab_with_text(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    [NSApplication sharedApplication];
    NSWindow *window = new_window(420, 260);
    NSTabView *tabs = [[NSTabView alloc] initWithFrame:NSMakeRect(0, 0, 420, 260)];
    NSTabViewItem *a = tab_item(@"Info"), *b = tab_item(@"Lyrics");
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.borderType = NSBezelBorder;
    scroll.frame = NSMakeRect(10, 10, 380, 190);
    NSTextView *view = scroll.documentView;
    view.editable = NO;
    [b.view addSubview:scroll];
    [tabs addTabViewItem:a];
    [tabs addTabViewItem:b];
    [window.contentView addSubview:tabs];
    [window makeKeyAndOrderFront:nil];
    [tabs selectTabViewItem:b];
    view.textStorage.attributedString = attributed(@"", attributes_of(12, NO, NSColor.blackColor));
    [view.textStorage appendAttributedString:attributed(@"Heading in bold red\n", attributes_of(18, YES, NSColor.redColor))];
    [view.textStorage appendAttributedString:attributed(@"Plain text in the font of the view,\n", attributes_of(12, NO, NSColor.blackColor))];
    [view.textStorage appendAttributedString:attributed(@"then blue text and \u00e9\u00e8 accents.\n", attributes_of(14, NO, NSColor.blueColor))];
    pump();
    CRRender r = render_view(window.contentView);
    ASSERT_TRUE(r.pixels != NULL);
    cairo_surface_t *s = cairo_image_surface_create_for_data((unsigned char *)r.pixels, CAIRO_FORMAT_RGB24, r.width, r.height, r.width * 4);
    cairo_surface_write_to_png(s, [[NSString stringWithFormat:@"%s/tabstext.png", folder] UTF8String]);
    cairo_surface_destroy(s);
    render_free(r);
    [window close];
}
#endif

void run_tabs_text_tests(void) {
#ifndef _WIN32
    RUN_TEST(test_picture_of_a_tab_with_text);
#endif
    RUN_TEST(test_tab_delegate_and_selection);
    RUN_TEST(test_tab_item_default_view_hit_and_rapid_switch);
    RUN_TEST(test_tab_pages_and_geometry);
    RUN_TEST(test_tab_item_at_point);
    RUN_TEST(test_tab_size_follows_page);
    RUN_TEST(test_tab_user_picks);
    RUN_TEST(test_text_strings_and_attributes);
    RUN_TEST(test_text_font_and_colour_of_the_view);
    RUN_TEST(test_text_selection_indexes);
    RUN_TEST(test_text_scrolls_as_a_log);
    RUN_TEST(test_text_log_follows_messages_in_a_row);
    RUN_TEST(test_text_menu_actions);
    RUN_TEST(test_text_undo);
    RUN_TEST(test_text_find);
    RUN_TEST(test_text_in_tab_page);
}
