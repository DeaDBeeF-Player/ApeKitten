/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Suite "textutf16" (N189c): text which has emoji, combining marks, Cyrillic and CR LF in it, where the indexes of an
 * NSString (UTF-16 units) meet a toolkit's text widget (GTK: code points; Windows: UTF-16 units with CR LF as one) and
 * the other places which cut or measure text: the selection of an NSTextView set and read back, a selection which
 * starts or ends between the two halves of an emoji, a position past the end, scrolling, find, the text storage with
 * attribute runs which end inside an emoji, undo of typing and deleting, the ellipsis of a table header, the runs of an
 * attributed string, %C, and the text of a text field. The same file runs on every backend (also the Windows program).
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#ifdef _WIN32
#import "../ApeKitten/AppKit/win32/_cr_win32_control.h"
#include <richedit.h>
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#else
#import "gtk_test_helpers.h"
#include "../ApeKitten/AppKit/gtk/_cr_internal_gtk.h"
#endif

/* (a COM header brought along defines it as struct) */
#undef interface

@interface NSTextView (TUValidation)
- (BOOL)validateMenuItem:(NSMenuItem *)menuItem;
@end

extern NSString *_CRHeaderTitleToFit(NSString *title, NSDictionary *attributes, CGFloat room);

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

static NSWindow *new_window(int width, int height) {
    return [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                       styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskResizable
                                         backing:NSBackingStoreBuffered
                                           defer:NO];
}

/* Cyrillic (6 units), a space, an emoji (2), " мир" (4), CR LF (2), "e" and a combining acute accent (2), a space, a
   second emoji (2) and "!": 21 units, 19 characters on GTK, 20 in the control of Windows */
#define MIXED_TEXT @"\u041F\u0440\u0438\u0432\u0435\u0442 \U0001F600 \u043C\u0438\u0440\r\ne\u0301 \U0001F3B5!"

/* The indexes at which a selection may begin or end: not between the halves of an emoji, not inside the CR LF */
static const NSUInteger g_bounds[] = { 0, 3, 7, 9, 13, 15, 17, 18, 20, 21 };
#define BOUND_COUNT (sizeof(g_bounds) / sizeof(g_bounds[0]))

/* The text view in a window and a scroll view, with the text, showing */
static NSTextView *new_view(NSWindow *window, NSString *text) {
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(0, 0, 300, 200);
    NSTextView *view = scroll.documentView;
    [window.contentView addSubview:scroll];
    [window makeKeyAndOrderFront:nil];
    view.string = text;
    [window makeFirstResponder:view];
    pump();
    return view;
}

static BOOL well_formed(NSString *s) {
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if ((c & 0xFC00) == 0xD800) {
            if (i + 1 >= s.length || ([s characterAtIndex:i + 1] & 0xFC00) != 0xDC00) return NO;
            i++;
        } else if ((c & 0xFC00) == 0xDC00) {
            return NO;
        } else if (c == 0xFFFD) {
            return NO;
        }
    }
    return YES;
}

#ifdef _WIN32
static HWND hwnd_of(NSView *view) {
    return _cr_win32_view([view _peer])->hwnd;
}
#endif

/* What the user does: the text goes into the widget as typed (and is a step of its undo history) */
static void user_types(NSTextView *view, NSString *s) {
#ifdef _WIN32
    NSUInteger n = s.length;
    unichar *units = calloc(n + 1, sizeof(unichar));
    [s getCharacters:units range:NSMakeRange(0, n)];
    SendMessageW(hwnd_of(view), EM_REPLACESEL, TRUE, (LPARAM)units);
    free(units);
#else
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW([view _gtkWidget]));
    gtk_text_buffer_insert_interactive_at_cursor(buf, s.UTF8String, -1, TRUE);
#endif
    pump();
}

/* --- The selection --- */

static void test_textutf16_selection_round_trips(void) {
    [NSApplication sharedApplication];
    NSWindow *window = new_window(320, 240);
    NSTextView *view = new_view(window, MIXED_TEXT);
    ASSERT_EQ(view.string.length, 21);
    ASSERT_TRUE([view.string isEqualToString:MIXED_TEXT]);
    for (NSUInteger i = 0; i < BOUND_COUNT; i++) {
        for (NSUInteger j = i; j < BOUND_COUNT; j++) {
            NSRange want = NSMakeRange(g_bounds[i], g_bounds[j] - g_bounds[i]);
            view.selectedRange = want;
            NSRange got = view.selectedRange;
            if (got.location != want.location || got.length != want.length) {
                fprintf(stderr, "    selection (%lu,%lu) came back (%lu,%lu)\n", (unsigned long)want.location,
                        (unsigned long)want.length, (unsigned long)got.location, (unsigned long)got.length);
            }
            ASSERT_EQ(got.location, want.location);
            ASSERT_EQ(got.length, want.length);
        }
    }
    /* the selected text is what the indexes say */
    view.selectedRange = NSMakeRange(7, 2);
    ASSERT_TRUE([[view.string substringWithRange:view.selectedRange] isEqualToString:@"\U0001F600"]);
    view.selectedRange = NSMakeRange(15, 2);
    ASSERT_TRUE([[view.string substringWithRange:view.selectedRange] isEqualToString:@"e\u0301"]);
    view.selectedRange = NSMakeRange(0, 6);
    ASSERT_TRUE([[view.string substringWithRange:view.selectedRange] isEqualToString:@"\u041F\u0440\u0438\u0432\u0435\u0442"]);
    /* an insertion point and a selection of the whole text */
    view.selectedRange = NSMakeRange(21, 0);
    ASSERT_EQ(view.selectedRange.location, 21);
    ASSERT_EQ(view.selectedRange.length, 0);
    view.selectedRange = NSMakeRange(0, 21);
    ASSERT_EQ(view.selectedRange.length, 21);
    [view selectAll:nil];
    ASSERT_EQ(view.selectedRange.location, 0);
    ASSERT_EQ(view.selectedRange.length, 21);
#ifdef _WIN32
    /* the control counts the CR LF as one, the emoji as two units: what it holds is what the indexes become */
    CHARRANGE cr;
    view.selectedRange = NSMakeRange(17, 4);
    SendMessageW(hwnd_of(view), EM_EXGETSEL, 0, (LPARAM)&cr);
    ASSERT_EQ(cr.cpMin, 16);
    ASSERT_EQ(cr.cpMax, 20);
    view.selectedRange = NSMakeRange(7, 2);
    SendMessageW(hwnd_of(view), EM_EXGETSEL, 0, (LPARAM)&cr);
    ASSERT_EQ(cr.cpMin, 7);
    ASSERT_EQ(cr.cpMax, 9);
#else
    /* GTK counts code points: the emoji is one, CR and LF are two */
    GtkTextBuffer *buf = gtk_text_view_get_buffer(GTK_TEXT_VIEW([view _gtkWidget]));
    GtkTextIter a, b;
    view.selectedRange = NSMakeRange(7, 2);
    ASSERT_TRUE(gtk_text_buffer_get_selection_bounds(buf, &a, &b));
    ASSERT_EQ(gtk_text_iter_get_offset(&a), 7);
    ASSERT_EQ(gtk_text_iter_get_offset(&b), 8);
    view.selectedRange = NSMakeRange(17, 4);
    ASSERT_TRUE(gtk_text_buffer_get_selection_bounds(buf, &a, &b));
    ASSERT_EQ(gtk_text_iter_get_offset(&a), 16);
    ASSERT_EQ(gtk_text_iter_get_offset(&b), 19);
#endif
    [window close];
}

static void test_textutf16_selection_inside_an_emoji(void) {
    [NSApplication sharedApplication];
    NSWindow *window = new_window(320, 240);
    NSTextView *view = new_view(window, MIXED_TEXT);
    /* an index between the two halves of the emoji (7, 8) is taken as after it, and nothing is damaged */
    view.selectedRange = NSMakeRange(8, 3);
    ASSERT_EQ(view.selectedRange.location, 9);
    ASSERT_EQ(view.selectedRange.length, 2);
    view.selectedRange = NSMakeRange(7, 1);
    ASSERT_EQ(view.selectedRange.location, 7);
    ASSERT_EQ(view.selectedRange.length, 2);
    view.selectedRange = NSMakeRange(8, 1); /* only the low half */
    ASSERT_EQ(view.selectedRange.location, 9);
    ASSERT_EQ(view.selectedRange.length, 0);
    view.selectedRange = NSMakeRange(6, 3);
    ASSERT_EQ(view.selectedRange.location, 6);
    ASSERT_EQ(view.selectedRange.length, 3);
    ASSERT_TRUE([view.string isEqualToString:MIXED_TEXT]);
    ASSERT_TRUE(well_formed([view.string substringWithRange:view.selectedRange]));
    /* a position and a length past the end are the end */
    view.selectedRange = NSMakeRange(100, 5);
    ASSERT_EQ(view.selectedRange.location, 21);
    ASSERT_EQ(view.selectedRange.length, 0);
    view.selectedRange = NSMakeRange(5, 500);
    ASSERT_EQ(view.selectedRange.location, 5);
    ASSERT_EQ(view.selectedRange.length, 16);
    view.selectedRange = NSMakeRange(5, NSUIntegerMax);
    ASSERT_EQ(view.selectedRange.location, 5);
    ASSERT_EQ(view.selectedRange.length, 16);
    ASSERT_TRUE([view.string isEqualToString:MIXED_TEXT]);
    /* the text of an emoji alone, and an empty text */
    view.string = @"\U0001F600";
    view.selectedRange = NSMakeRange(0, 2);
    ASSERT_EQ(view.selectedRange.length, 2);
    view.selectedRange = NSMakeRange(1, 1);
    ASSERT_EQ(view.selectedRange.location, 2);
    ASSERT_EQ(view.selectedRange.length, 0);
    view.string = @"";
    view.selectedRange = NSMakeRange(0, 3);
    ASSERT_EQ(view.selectedRange.length, 0);
    [window close];
}

/* The selection of a text which the program lets grow */
static void test_textutf16_selection_while_text_comes(void) {
    [NSApplication sharedApplication];
    NSWindow *window = new_window(320, 240);
    NSTextView *view = new_view(window, @"\U0001F600\r\nb");
    view.selectedRange = NSMakeRange(2, 3);
    [view.textStorage appendAttributedString:[[NSAttributedString alloc] initWithString:@"\U0001F3B5\u0416" attributes:nil]];
    ASSERT_EQ(view.selectedRange.location, 2);
    ASSERT_EQ(view.selectedRange.length, 3);
    ASSERT_EQ(view.string.length, 8);
    view.selectedRange = NSMakeRange(view.string.length, 0);
    [view.textStorage appendAttributedString:[[NSAttributedString alloc] initWithString:@"\U0001F600" attributes:nil]];
    ASSERT_EQ(view.selectedRange.location, 10);
    ASSERT_EQ(view.selectedRange.length, 0);
    [window close];
}

/* --- Scrolling and find --- */

static void test_textutf16_scroll_range_to_visible(void) {
    [NSApplication sharedApplication];
    NSWindow *window = new_window(320, 120);
    NSMutableString *text = [NSMutableString string];
    for (int i = 0; i < 80; i++) [text appendFormat:@"\u0421\u0442\u0440\u043E\u043A\u0430 %d \U0001F600\r\n", i];
    NSTextView *view = new_view(window, text);
    NSUInteger length = view.string.length;
    view.selectedRange = NSMakeRange(3, 3);
    /* places of an emoji, between its halves, of a combining mark, the end, and past it: none of them fails */
    NSUInteger at = [view.string rangeOfString:@"79 \U0001F600"].location;
    ASSERT_TRUE(at != NSNotFound);
    [view scrollRangeToVisible:NSMakeRange(at + 3, 2)];
    [view scrollRangeToVisible:NSMakeRange(at + 4, 1)];
    [view scrollRangeToVisible:NSMakeRange(0, 0)];
    [view scrollRangeToVisible:NSMakeRange(length, 0)];
    [view scrollRangeToVisible:NSMakeRange(length + 50, 3)];
    pump();
    /* scrolling does not move the selection */
    ASSERT_EQ(view.selectedRange.location, 3);
    ASSERT_EQ(view.selectedRange.length, 3);
    ASSERT_TRUE([view.string isEqualToString:text]);
    [window close];
}

static void test_textutf16_find(void) {
    [NSApplication sharedApplication];
    NSWindow *window = new_window(320, 200);
    NSScrollView *scroll = [NSTextView scrollableTextView];
    scroll.frame = NSMakeRect(0, 0, 300, 200);
    NSTextView *view = scroll.documentView;
    view.usesFindPanel = YES;
    [window.contentView addSubview:scroll];
    [window makeKeyAndOrderFront:nil];
    /* "one ", the emoji (4,5), " ", "two" at 7, " ", the emoji (11,12), " ", "Two" at 14 */
    view.string = @"one \U0001F600 two \U0001F600 Two";
    pump();
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Find"
                                                  action:@selector(performFindPanelAction:)
                                           keyEquivalent:@""];
    view.selectedRange = NSMakeRange(7, 3);
    item.tag = 7; /* use the selection */
    [view performFindPanelAction:item];
    item.tag = 2; /* next */
    [view performFindPanelAction:item];
    ASSERT_EQ(view.selectedRange.location, 14);
    ASSERT_EQ(view.selectedRange.length, 3);
    [view performFindPanelAction:item]; /* wraps around */
    ASSERT_EQ(view.selectedRange.location, 7);
    item.tag = 3; /* previous */
    [view performFindPanelAction:item];
    ASSERT_EQ(view.selectedRange.location, 14);
    /* what is searched for is an emoji */
    view.selectedRange = NSMakeRange(4, 2);
    item.tag = 7;
    [view performFindPanelAction:item];
    item.tag = 2;
    [view performFindPanelAction:item];
    ASSERT_EQ(view.selectedRange.location, 11);
    ASSERT_EQ(view.selectedRange.length, 2);
    [view performFindPanelAction:item];
    ASSERT_EQ(view.selectedRange.location, 4);
    ASSERT_EQ(view.selectedRange.length, 2);
    [window close];
}

/* --- The text storage --- */

static NSAttributedString *attributed(NSString *string, NSDictionary *attributes) {
    return [[NSAttributedString alloc] initWithString:string attributes:attributes];
}

static void test_textutf16_text_storage_runs_inside_an_emoji(void) {
    [NSApplication sharedApplication];
    NSWindow *window = new_window(320, 240);
    NSTextView *view = new_view(window, @"");
    NSColor *red = [NSColor redColor];
    NSString *text = @"a\U0001F600b\u0416";
    /* a run which ends between the halves of the emoji: the widget gets the emoji whole */
    NSMutableAttributedString *ms = [[NSMutableAttributedString alloc] initWithString:text attributes:nil];
    [ms addAttribute:NSForegroundColorAttributeName value:red range:NSMakeRange(1, 1)];
    [ms addAttribute:NSFontAttributeName value:[NSFont boldSystemFontOfSize:14] range:NSMakeRange(3, 1)];
    [view.textStorage setAttributedString:ms];
    ASSERT_TRUE([view.string isEqualToString:text]);
    ASSERT_EQ(view.string.length, 5);
    ASSERT_TRUE([view.textStorage.string isEqualToString:text]);
    /* appending text which has such a run */
    [view.textStorage appendAttributedString:ms];
    ASSERT_TRUE([view.string isEqualToString:[text stringByAppendingString:text]]);
    ASSERT_EQ(view.textStorage.length, 10);
    /* attributes added over half an emoji (and over the whole text) do not touch the text */
    [view.textStorage addAttribute:NSForegroundColorAttributeName value:red range:NSMakeRange(6, 1)];
    ASSERT_TRUE([view.string isEqualToString:[text stringByAppendingString:text]]);
    [view.textStorage addAttribute:NSFontAttributeName value:[NSFont systemFontOfSize:15] range:NSMakeRange(0, 10)];
    ASSERT_TRUE([view.string isEqualToString:[text stringByAppendingString:text]]);
    view.selectedRange = NSMakeRange(6, 2);
    ASSERT_EQ(view.selectedRange.location, 6);
    ASSERT_EQ(view.selectedRange.length, 2);
    /* the string set on the view goes to the storage in the same units */
    view.string = MIXED_TEXT;
    ASSERT_EQ(view.textStorage.length, 21);
    ASSERT_TRUE([view.textStorage.string isEqualToString:MIXED_TEXT]);
    [window close];
}

/* --- Undo --- */

static void test_textutf16_undo(void) {
    [NSApplication sharedApplication];
    NSWindow *window = new_window(320, 240);
    NSTextView *view = new_view(window, @"a\r\n\U0001F600b");
    NSMenuItem *undo = [[NSMenuItem alloc] initWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@""];
    NSMenuItem *redo = [[NSMenuItem alloc] initWithTitle:@"Redo" action:@selector(redo:) keyEquivalent:@""];
    if (![view respondsToSelector:@selector(undo:)]) SKIP_TEST("this backend's text view has no undo");
    view.allowsUndo = YES;
    NSString *before = @"a\r\n\U0001F600b";
    /* typed after the emoji */
    view.selectedRange = NSMakeRange(5, 0);
    user_types(view, @"\U0001F3B5\u0416");
    ASSERT_TRUE([view.string isEqualToString:@"a\r\n\U0001F600\U0001F3B5\u0416b"]);
    ASSERT_TRUE([view validateMenuItem:undo]);
    [view performSelector:@selector(undo:) withObject:nil];
    ASSERT_TRUE([view.string isEqualToString:before]);
    ASSERT_TRUE([view validateMenuItem:redo]);
    [view performSelector:@selector(redo:) withObject:nil];
    ASSERT_TRUE([view.string isEqualToString:@"a\r\n\U0001F600\U0001F3B5\u0416b"]);
    [view performSelector:@selector(undo:) withObject:nil];
    ASSERT_TRUE([view.string isEqualToString:before]);
    /* deleted: the emoji, and the line break with it */
    view.selectedRange = NSMakeRange(1, 4);
    [view delete:nil];
    ASSERT_TRUE([view.string isEqualToString:@"ab"]);
    ASSERT_TRUE([view validateMenuItem:undo]);
    [view performSelector:@selector(undo:) withObject:nil];
    ASSERT_TRUE([view.string isEqualToString:before]);
    ASSERT_TRUE(well_formed(view.string));
    /* the selection is in the units of the string after an undo as before it */
    view.selectedRange = NSMakeRange(5, 1);
    ASSERT_TRUE([[view.string substringWithRange:view.selectedRange] isEqualToString:@"b"]);
    [window close];
}

/* --- Table header --- */

static void test_textutf16_header_ellipsis(void) {
    [NSApplication sharedApplication];
    NSDictionary *attributes = @{ NSFontAttributeName: [NSFont systemFontOfSize:11] };
    NSString *titles[] = {
        @"\U0001F600\U0001F600\U0001F600\U0001F600\U0001F600\U0001F600",
        @"e\u0301e\u0301e\u0301e\u0301e\u0301e\u0301e\u0301e\u0301",
        @"\u041F\u0440\u0438\u0432\u0435\u0442 \U0001F3B5 \u043C\u0438\u0440 \U0001F3B5 end",
        @"a\U0001F600b\U0001F600c\U0001F600d\U0001F600e",
    };
    for (size_t t = 0; t < sizeof(titles) / sizeof(titles[0]); t++) {
        NSString *title = titles[t];
        CGFloat full = [title sizeWithAttributes:attributes].width;
        ASSERT_TRUE([_CRHeaderTitleToFit(title, attributes, full + 1) isEqualToString:title]);
        for (CGFloat room = 0; room < full; room += 1.5) {
            NSString *shown = _CRHeaderTitleToFit(title, attributes, room);
            ASSERT_TRUE([shown hasSuffix:@"\u2026"]);
            NSString *kept = [shown substringToIndex:shown.length - 1];
            /* a prefix of the title which is cut between characters, never inside an emoji or after only the base of a
               letter with an accent */
            ASSERT_TRUE([title hasPrefix:kept]);
            ASSERT_TRUE(well_formed(kept));
            if (kept.length < title.length) {
                ASSERT_EQ([title rangeOfComposedCharacterSequenceAtIndex:kept.length].location, kept.length);
            }
            /* it fits, unless only the ellipsis is left */
            if (kept.length) ASSERT_TRUE([shown sizeWithAttributes:attributes].width <= room + 0.01);
        }
    }
    /* what is shortest: the ellipsis */
    ASSERT_TRUE([_CRHeaderTitleToFit(@"\U0001F600\U0001F600", attributes, 0) isEqualToString:@"\u2026"]);
    /* a title of one character is shown as it is */
    ASSERT_TRUE([_CRHeaderTitleToFit(@"\U0001F600", attributes, 0) isEqualToString:@"\U0001F600"]);
}

/* --- Attributed strings, %C, text fields --- */

static void test_textutf16_attributed_string_runs(void) {
    NSMutableAttributedString *ms = [[NSMutableAttributedString alloc]
        initWithString:@"a\U0001F600b\U0001F3B5" attributes:@{ @"k": @"1" }];
    ASSERT_EQ(ms.length, 6);
    [ms addAttribute:@"j" value:@"2" range:NSMakeRange(1, 2)]; /* the emoji */
    NSRange r;
    NSDictionary *d = [ms attributesAtIndex:2 effectiveRange:&r];
    ASSERT_EQ(r.location, 1);
    ASSERT_EQ(r.length, 2);
    ASSERT_STR_EQ([d[@"j"] UTF8String], "2");
    ASSERT_STR_EQ([d[@"k"] UTF8String], "1");
    d = [ms attributesAtIndex:5 effectiveRange:&r];
    ASSERT_EQ(r.location, 3);
    ASSERT_EQ(r.length, 3);
    ASSERT_TRUE(d[@"j"] == nil);
    d = [ms attributesAtIndex:0 effectiveRange:&r];
    ASSERT_EQ(r.location, 0);
    ASSERT_EQ(r.length, 1);
    /* appended: the run starts where the text ended, in units */
    [ms appendAttributedString:[[NSAttributedString alloc] initWithString:@"\U0001F600" attributes:@{ @"z": @"3" }]];
    ASSERT_EQ(ms.length, 8);
    ASSERT_EQ(ms.string.length, 8);
    d = [ms attributesAtIndex:7 effectiveRange:&r];
    ASSERT_EQ(r.location, 6);
    ASSERT_EQ(r.length, 2);
    ASSERT_STR_EQ([d[@"z"] UTF8String], "3");
    /* the string of a run is the emoji whole */
    ASSERT_TRUE([[ms.string substringWithRange:r] isEqualToString:@"\U0001F600"]);
    /* an attribute over only half an emoji makes runs of one unit; the runs still cover the text */
    [ms addAttribute:@"h" value:@"4" range:NSMakeRange(7, 1)];
    NSUInteger covered = 0, at = 0;
    while (at < ms.length) {
        [ms attributesAtIndex:at effectiveRange:&r];
        ASSERT_EQ(r.location, at);
        ASSERT_TRUE(r.length > 0);
        covered += r.length;
        at += r.length;
    }
    ASSERT_EQ(covered, 8);
    /* Cyrillic: one unit each, two bytes each */
    NSAttributedString *c = attributed(@"\u041F\u0440\u0438", nil);
    ASSERT_EQ(c.length, 3);
    [c attributesAtIndex:2 effectiveRange:&r];
    ASSERT_EQ(r.length, 3);
}

/* N189d: the runs of an attributed string over text of every kind (emoji, combining marks, CR LF, Cyrillic): ranges in
   units, whole emoji as the text of a run, an attribute across a pair and across the boundary of two appended strings,
   merging of equal neighbours, the text of each run read back. (No byte range helper: the layout step takes the text of
   a run with substringWithRange:, which converts from units itself.) */
static void test_textutf16_attributed_string_pairs_and_boundaries(void) {
    /* "e" + combining acute (2 units, one character), CR LF (2 units), "Ж" (1 unit), an emoji (2), "z" */
    NSString *text = @"e\u0301\r\n\u0416\U0001F600z";
    NSMutableAttributedString *ms = [[NSMutableAttributedString alloc] initWithString:text attributes:@{ @"k": @"1" }];
    ASSERT_EQ(ms.length, 8);
    NSRange r;
    /* an attribute across the combining pair and the CR LF: one run, in units */
    [ms addAttribute:@"j" value:@"2" range:NSMakeRange(0, 4)];
    [ms attributesAtIndex:3 effectiveRange:&r];
    ASSERT_EQ(r.location, 0);
    ASSERT_EQ(r.length, 4);
    ASSERT_TRUE([[ms.string substringWithRange:r] isEqualToString:@"e\u0301\r\n"]);
    /* the rest is one run: Cyrillic, the emoji and z */
    [ms attributesAtIndex:4 effectiveRange:&r];
    ASSERT_EQ(r.location, 4);
    ASSERT_EQ(r.length, 4);
    ASSERT_TRUE([[ms.string substringWithRange:r] isEqualToString:@"\u0416\U0001F600z"]);
    /* over the emoji alone: the text of the run is it whole, the neighbours are cut at its units */
    [ms addAttribute:@"e" value:@"3" range:NSMakeRange(5, 2)];
    [ms attributesAtIndex:5 effectiveRange:&r];
    ASSERT_EQ(r.location, 5);
    ASSERT_EQ(r.length, 2);
    ASSERT_TRUE([[ms.string substringWithRange:r] isEqualToString:@"\U0001F600"]);
    [ms attributesAtIndex:4 effectiveRange:&r];
    ASSERT_EQ(r.location, 4);
    ASSERT_EQ(r.length, 1);
    [ms attributesAtIndex:7 effectiveRange:&r];
    ASSERT_EQ(r.location, 7);
    ASSERT_EQ(r.length, 1);
    /* the same attribute value on the neighbours makes one run again */
    [ms removeAttribute:@"e" range:NSMakeRange(5, 2)];
    [ms attributesAtIndex:4 effectiveRange:&r];
    ASSERT_EQ(r.location, 4);
    ASSERT_EQ(r.length, 4);
    /* two strings appended: the second starts where the first ends in units, however long in bytes */
    NSMutableAttributedString *p = [[NSMutableAttributedString alloc] init];
    [p appendAttributedString:attributed(@"\U0001F600\u0416", @{ @"k": @"a" })];
    [p appendAttributedString:attributed(@"e\u0301", @{ @"k": @"b" })];
    [p appendAttributedString:attributed(@"\r\n", @{ @"k": @"b" })];
    [p appendAttributedString:attributed(@"\U0001F3B5", @{ @"k": @"c" })];
    ASSERT_EQ(p.length, 9);
    NSDictionary *d = [p attributesAtIndex:3 effectiveRange:&r];
    ASSERT_EQ(r.location, 3);
    ASSERT_EQ(r.length, 4); /* "e", acute, CR, LF: the last two strings have equal attributes */
    ASSERT_STR_EQ([d[@"k"] UTF8String], "b");
    ASSERT_TRUE([[p.string substringWithRange:r] isEqualToString:@"e\u0301\r\n"]);
    [p attributesAtIndex:8 effectiveRange:&r];
    ASSERT_EQ(r.location, 7);
    ASSERT_EQ(r.length, 2);
    ASSERT_EQ([p attributesAtIndex:6 effectiveRange:&r].count, 1);
    ASSERT_EQ(r.location, 3);
    /* the sum of the lengths of all runs, and the text of all runs joined, is the string */
    NSMutableString *joined = [NSMutableString string];
    NSUInteger at = 0, total = 0;
    while (at < p.length) {
        [p attributesAtIndex:at effectiveRange:&r];
        ASSERT_EQ(r.location, at);
        [joined appendString:[p.string substringWithRange:r]];
        total += r.length;
        at += r.length;
    }
    ASSERT_EQ(total, p.length);
    ASSERT_TRUE([joined isEqualToString:p.string]);
    /* an emoji replaced by Cyrillic: the later runs move by one unit */
    [p replaceCharactersInRange:NSMakeRange(0, 2) withString:@"\u0416"];
    ASSERT_EQ(p.length, 8);
    [p attributesAtIndex:0 effectiveRange:&r];
    ASSERT_EQ(r.location, 0);
    ASSERT_EQ(r.length, 2);
    [p attributesAtIndex:3 effectiveRange:&r];
    ASSERT_EQ(r.location, 2);
    ASSERT_EQ(r.length, 4);
    [p attributesAtIndex:7 effectiveRange:&r];
    ASSERT_EQ(r.location, 6);
    ASSERT_EQ(r.length, 2);
}

static void test_textutf16_format_unichar(void) {
    NSString *s = [NSString stringWithFormat:@"[%C%C]", (unichar)0x0416, (unichar)'x'];
    ASSERT_TRUE([s isEqualToString:@"[\u0416x]"]);
    ASSERT_EQ(s.length, 4);
    /* the two halves of an emoji one after the other are each alone: U+FFFD (the text is UTF-8) */
    NSString *half = [NSString stringWithFormat:@"%C", (unichar)0xD83D];
    ASSERT_TRUE([half isEqualToString:@"\uFFFD"]);
    NSString *euro = [NSString stringWithFormat:@"%C", (unichar)0x20AC];
    ASSERT_TRUE([euro isEqualToString:@"\u20AC"]);
    NSString *nul = [NSString stringWithFormat:@"a%Cb", (unichar)0];
    ASSERT_TRUE([nul isEqualToString:@"ab"]);
    NSString *mutableText = [NSMutableString stringWithFormat:@"%C", (unichar)0x0416];
    ASSERT_TRUE([mutableText isEqualToString:@"\u0416"]);
}

static void test_textutf16_text_field_text(void) {
    [NSApplication sharedApplication];
    NSWindow *window = new_window(320, 120);
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(10, 10, 280, 24)];
    [window.contentView addSubview:field];
    [window makeKeyAndOrderFront:nil];
    field.stringValue = @"\u041F\u0440\u0438\u0432\u0435\u0442 \U0001F600 e\u0301 \U0001F3B5";
    pump();
    ASSERT_TRUE([field.stringValue isEqualToString:@"\u041F\u0440\u0438\u0432\u0435\u0442 \U0001F600 e\u0301 \U0001F3B5"]);
    ASSERT_EQ(field.stringValue.length, 15);
    NSTextField *label = [NSTextField labelWithString:@"\U0001F600 \u0416"];
    ASSERT_EQ(label.stringValue.length, 4);
    [window close];
}

void run_textutf16_tests(void) {
    RUN_TEST(test_textutf16_selection_round_trips);
    RUN_TEST(test_textutf16_selection_inside_an_emoji);
    RUN_TEST(test_textutf16_selection_while_text_comes);
    RUN_TEST(test_textutf16_scroll_range_to_visible);
    RUN_TEST(test_textutf16_find);
    RUN_TEST(test_textutf16_text_storage_runs_inside_an_emoji);
    RUN_TEST(test_textutf16_undo);
    RUN_TEST(test_textutf16_header_ellipsis);
    RUN_TEST(test_textutf16_attributed_string_runs);
    RUN_TEST(test_textutf16_attributed_string_pairs_and_boundaries);
    RUN_TEST(test_textutf16_format_unichar);
    RUN_TEST(test_textutf16_text_field_text);
}
