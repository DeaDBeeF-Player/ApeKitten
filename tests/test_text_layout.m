/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The shared layout of attributed strings (suite "textlayout"; --suite=textlayout, part of the Windows test program
 * too): AppKit/_CRTextLayout.m, which breaks an NSAttributedString into lines of runs over the primitives of
 * backend/_crb_text.h, and the drawing of NSAttributedString and NSString which uses it. The relations are asserted,
 * not the metrics of one font (the fonts differ between the backends): lines fit the width, the number of lines
 * grows as the width shrinks, a truncated line ends with an ellipsis and fits, runs are in order, an emoji is never
 * split. The drawing is checked on pixels: a bitmap context for the layout, and the rendering of a view
 * (tests/render_view.h) for the drawing of attributed strings.
 */
#import <Cocoa/Cocoa.h>
#import "test_harness.h"
#import "../ApeKitten/AppKit/_CRDrawing.h"
#import "../ApeKitten/AppKit/_CRTextLayout.h"
#include "render_view.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#import "win32/test_png.h"
extern void _CRPlatformPumpMainLoop(unsigned int milliseconds);
#endif

static NSString *const kLong = @"The quick brown fox jumps over the lazy dog and keeps running far away";

static NSDictionary *plain_attributes(CGFloat size) {
    return @{ NSFontAttributeName : [NSFont systemFontOfSize:size], NSForegroundColorAttributeName : [NSColor blackColor] };
}

static NSMutableAttributedString *string_of(NSString *text) {
    return [[NSMutableAttributedString alloc] initWithString:text attributes:plain_attributes(14)];
}

static _CRTextLayout *layout_of(NSAttributedString *s, CGFloat width, NSUInteger mode, NSUInteger maxLines) {
    return [[_CRTextLayout alloc] initWithAttributedString:s width:width lineBreakMode:mode maxLines:maxLines];
}

static NSString *line_text(_CRTextLayoutLine *line) {
    NSMutableString *text = [NSMutableString string];
    for (_CRTextLayoutRun *run in line.runs) [text appendString:run.text];
    return text;
}

/* The text of the runs which are not an ellipsis */
static NSString *line_shown(_CRTextLayoutLine *line) {
    NSMutableString *text = [NSMutableString string];
    for (_CRTextLayoutRun *run in line.runs) if (!run.isEllipsis) [text appendString:run.text];
    return text;
}

static NSString *without_spaces(NSString *s) {
    return [s stringByReplacingOccurrencesOfString:@" " withString:@""];
}

static NSAttributedString *with_paragraph(NSString *text, void (^configure)(NSMutableParagraphStyle *)) {
    NSMutableAttributedString *s = string_of(text);
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    configure(style);
    [s addAttribute:NSParagraphStyleAttributeName value:style range:NSMakeRange(0, s.length)];
    return s;
}

static const CGFloat kEps = 0.01;

#define ASSERT_NSEQ(a, b) ASSERT_TRUE([(a) isEqualToString:(b)])

/* --- Lines --- */

static void test_textlayout_empty_string(void) {
    _CRTextLayout *l = layout_of(string_of(@""), 100, NSLineBreakByWordWrapping, 0);
    ASSERT_EQ(l.lines.count, 1);
    ASSERT_EQ(l.lines[0].runs.count, 0);
    ASSERT_DOUBLE_EQ(l.lines[0].width, 0, kEps);
    ASSERT_TRUE(l.size.height > 4);
    ASSERT_DOUBLE_EQ(l.size.width, 0, kEps);
    /* and drawing it does nothing */
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    uint32_t pixels[16 * 16] = { 0 };
    CGContextRef cg = CGBitmapContextCreate(pixels, 16, 16, 8, 64, space, (uint32_t)kCGImageAlphaNoneSkipFirst);
    CGColorSpaceRelease(space);
    [l drawAtPoint:NSMakePoint(0, 0) inContext:cg];
    CGContextRelease(cg);
}

static void test_textlayout_only_newlines(void) {
    _CRTextLayout *l = layout_of(string_of(@"\n\n\n"), 0, NSLineBreakByWordWrapping, 0);
    ASSERT_EQ(l.lines.count, 3);
    for (_CRTextLayoutLine *line in l.lines) {
        ASSERT_EQ(line.runs.count, 0);
        ASSERT_DOUBLE_EQ(line.height, l.lines[0].height, kEps);
    }
    ASSERT_DOUBLE_EQ(l.lines[1].top, l.lines[0].height, kEps);
    ASSERT_DOUBLE_EQ(l.size.height, 3 * l.lines[0].height, kEps);
    /* \r\n is one terminator, and a text with a final terminator has no empty line behind it */
    ASSERT_EQ(layout_of(string_of(@"a\r\nb\r\n"), 0, NSLineBreakByWordWrapping, 0).lines.count, 2);
    ASSERT_EQ(layout_of(string_of(@"a\u2028b\u2029c"), 0, NSLineBreakByWordWrapping, 0).lines.count, 3);
}

static void test_textlayout_unbounded_is_one_line(void) {
    _CRTextLayout *l = layout_of(string_of(kLong), 0, NSLineBreakByWordWrapping, 0);
    ASSERT_EQ(l.lines.count, 1);
    ASSERT_TRUE(l.lines[0].width > 100);
    ASSERT_NSEQ(line_text(l.lines[0]), kLong);
    ASSERT_DOUBLE_EQ(l.size.width, l.lines[0].width, kEps);
    ASSERT_TRUE(l.lines[0].baseline > 0 && l.lines[0].baseline <= l.lines[0].height + kEps);
    ASSERT_TRUE(NSEqualRanges(l.lines[0].range, NSMakeRange(0, kLong.length)));
}

static void test_textlayout_wrapped_lines_fit(void) {
    NSMutableAttributedString *s = string_of(kLong);
    CGFloat widths[] = { 300, 200, 150, 100, 85 };
    for (size_t i = 0; i < sizeof(widths) / sizeof(widths[0]); i++) {
        _CRTextLayout *l = layout_of(s, widths[i], NSLineBreakByWordWrapping, 0);
        ASSERT_TRUE(l.lines.count >= 1);
        NSMutableString *all = [NSMutableString string];
        for (NSUInteger k = 0; k < l.lines.count; k++) {
            _CRTextLayoutLine *line = l.lines[k];
            ASSERT_TRUE(line.width <= widths[i] + kEps);
            ASSERT_TRUE(!line.truncated);
            [all appendString:line_text(line)];
            if (k + 1 < l.lines.count) {
                /* a break between words: the next line starts a word, the text before it ends in a space */
                NSUInteger end = NSMaxRange(line.range);
                ASSERT_TRUE(end < kLong.length && [kLong characterAtIndex:end] == ' ');
            }
        }
        ASSERT_NSEQ(without_spaces(all), without_spaces(kLong));
        ASSERT_TRUE(l.size.width <= widths[i] + kEps);
    }
}

static void test_textlayout_line_count_grows_as_width_shrinks(void) {
    NSMutableAttributedString *s = string_of(kLong);
    NSUInteger last = 0;
    CGFloat widths[] = { 2000, 400, 250, 180, 120, 90, 60, 40 };
    for (size_t i = 0; i < sizeof(widths) / sizeof(widths[0]); i++) {
        NSUInteger count = layout_of(s, widths[i], NSLineBreakByWordWrapping, 0).lines.count;
        ASSERT_TRUE(count >= last);
        last = count;
    }
    ASSERT_EQ(layout_of(s, 2000, NSLineBreakByWordWrapping, 0).lines.count, 1);
    ASSERT_TRUE(last > 3);
    /* and the height with it */
    ASSERT_TRUE(layout_of(s, 90, NSLineBreakByWordWrapping, 0).size.height >
                layout_of(s, 400, NSLineBreakByWordWrapping, 0).size.height);
}

static void test_textlayout_long_word_is_broken_between_characters(void) {
    NSString *word = @"Supercalifragilisticexpialidocious";
    _CRTextLayout *l = layout_of(string_of(word), 60, NSLineBreakByWordWrapping, 0);
    ASSERT_TRUE(l.lines.count > 1);
    NSMutableString *all = [NSMutableString string];
    for (_CRTextLayoutLine *line in l.lines) {
        ASSERT_TRUE(line.width <= 60 + kEps);
        ASSERT_TRUE(line.range.length >= 1);
        [all appendString:line_text(line)];
    }
    ASSERT_NSEQ(all, word);
}

static void test_textlayout_character_wrapping_breaks_inside_words(void) {
    NSString *text = @"abcdefghij klmnopqrst uvwxyz";
    _CRTextLayout *words = layout_of(string_of(text), 90, NSLineBreakByWordWrapping, 0);
    _CRTextLayout *chars = layout_of(string_of(text), 90, NSLineBreakByCharWrapping, 0);
    ASSERT_TRUE(chars.lines.count >= 2);
    for (_CRTextLayoutLine *line in chars.lines) ASSERT_TRUE(line.width <= 90 + kEps);
    /* characters fill the lines up, so there are no more lines than with words */
    ASSERT_TRUE(chars.lines.count <= words.lines.count);
    NSMutableString *all = [NSMutableString string];
    for (_CRTextLayoutLine *line in chars.lines) [all appendString:line_text(line)];
    ASSERT_NSEQ(without_spaces(all), without_spaces(text));
}

static void test_textlayout_hyphen_is_a_break_point(void) {
    NSString *text = @"well-known-state-of-the-art-technology-here";
    _CRTextLayout *l = layout_of(string_of(text), 110, NSLineBreakByWordWrapping, 0);
    ASSERT_TRUE(l.lines.count >= 2);
    for (NSUInteger k = 0; k + 1 < l.lines.count; k++) {
        NSUInteger end = NSMaxRange(l.lines[k].range);
        ASSERT_TRUE(end >= 1 && [text characterAtIndex:end - 1] == '-');
    }
}

static void test_textlayout_runs_are_in_order(void) {
    NSMutableAttributedString *s = string_of(kLong);
    [s addAttribute:NSForegroundColorAttributeName value:[NSColor redColor] range:NSMakeRange(10, 15)];
    [s addAttribute:NSFontAttributeName value:[NSFont boldSystemFontOfSize:18] range:NSMakeRange(30, 12)];
    _CRTextLayout *l = layout_of(s, 160, NSLineBreakByWordWrapping, 0);
    NSUInteger position = 0;
    for (_CRTextLayoutLine *line in l.lines) {
        CGFloat x = 0;
        for (_CRTextLayoutRun *run in line.runs) {
            ASSERT_TRUE(!run.isEllipsis);
            ASSERT_TRUE(run.range.location >= position);
            position = NSMaxRange(run.range);
            ASSERT_DOUBLE_EQ(run.x, x, kEps);
            x += run.width;
            ASSERT_NSEQ(run.text, [kLong substringWithRange:run.range]);
        }
        ASSERT_DOUBLE_EQ(line.width, x, kEps);
    }
    /* the lines are one under the other */
    for (NSUInteger k = 1; k < l.lines.count; k++) {
        ASSERT_DOUBLE_EQ(l.lines[k].top, l.lines[k - 1].top + l.lines[k - 1].height, kEps);
        ASSERT_TRUE(l.lines[k].baseline > l.lines[k - 1].baseline);
    }
}

static void test_textlayout_runs_of_a_line_add_up(void) {
    NSMutableAttributedString *s = string_of(@"Hello world");
    [s addAttribute:NSForegroundColorAttributeName value:[NSColor redColor] range:NSMakeRange(6, 5)];
    [s addAttribute:NSFontAttributeName value:[NSFont boldSystemFontOfSize:14] range:NSMakeRange(6, 5)];
    _CRTextLayout *l = layout_of(s, 0, NSLineBreakByWordWrapping, 0);
    ASSERT_EQ(l.lines.count, 1);
    ASSERT_EQ(l.lines[0].runs.count, 2);
    _CRTextLayoutRun *a = l.lines[0].runs[0], *b = l.lines[0].runs[1];
    ASSERT_NSEQ(a.text, @"Hello ");
    ASSERT_NSEQ(b.text, @"world");
    ASSERT_TRUE(!a.bold && b.bold);
    ASSERT_DOUBLE_EQ(b.x, a.width, kEps);
    ASSERT_DOUBLE_EQ(l.lines[0].width, a.width + b.width, kEps);
    ASSERT_TRUE(NSEqualRanges(a.range, NSMakeRange(0, 6)) && NSEqualRanges(b.range, NSMakeRange(6, 5)));
    /* the spaces are measured with the run */
    NSSize hello = [[[NSAttributedString alloc] initWithString:@"Hello " attributes:plain_attributes(14)] size];
    ASSERT_TRUE(a.width >= hello.width - 1.0 && a.width <= hello.width + 1.0);
}

static void test_textlayout_a_wrap_may_fall_inside_a_run_of_two_fonts(void) {
    NSMutableAttributedString *s = string_of(kLong);
    [s addAttribute:NSFontAttributeName value:[NSFont boldSystemFontOfSize:14] range:NSMakeRange(4, 30)];
    _CRTextLayout *l = layout_of(s, 140, NSLineBreakByWordWrapping, 0);
    ASSERT_TRUE(l.lines.count >= 3);
    for (_CRTextLayoutLine *line in l.lines) ASSERT_TRUE(line.width <= 140 + kEps);
}

/* --- Truncation --- */

static void test_textlayout_truncating_tail(void) {
    NSMutableAttributedString *s = string_of(kLong);
    [s addAttribute:NSForegroundColorAttributeName value:[NSColor redColor] range:NSMakeRange(20, 20)];
    _CRTextLayout *l = layout_of(s, 140, NSLineBreakByTruncatingTail, 0);
    ASSERT_EQ(l.lines.count, 1);
    _CRTextLayoutLine *line = l.lines[0];
    ASSERT_TRUE(line.truncated);
    ASSERT_TRUE(line.width <= 140 + kEps);
    _CRTextLayoutRun *last = line.runs.lastObject;
    ASSERT_TRUE(last.isEllipsis);
    ASSERT_NSEQ(last.text, @"\u2026");
    ASSERT_TRUE([kLong hasPrefix:line_shown(line)]);
    ASSERT_TRUE(line_shown(line).length > 5);
    ASSERT_TRUE(line_shown(line).length < kLong.length);
    /* a text which fits is not truncated */
    ASSERT_TRUE(!layout_of(s, 2000, NSLineBreakByTruncatingTail, 0).lines[0].truncated);
    /* a narrower width shows less */
    NSUInteger narrower = line_shown(layout_of(s, 80, NSLineBreakByTruncatingTail, 0).lines[0]).length;
    ASSERT_TRUE(narrower < line_shown(line).length);
}

static void test_textlayout_truncating_head_and_middle(void) {
    NSMutableAttributedString *s = string_of(kLong);
    [s addAttribute:NSForegroundColorAttributeName value:[NSColor blueColor] range:NSMakeRange(40, 20)];
    _CRTextLayout *head = layout_of(s, 140, NSLineBreakByTruncatingHead, 0);
    ASSERT_EQ(head.lines.count, 1);
    ASSERT_TRUE(head.lines[0].truncated && head.lines[0].width <= 140 + kEps);
    ASSERT_TRUE(head.lines[0].runs.firstObject.isEllipsis);
    ASSERT_TRUE([kLong hasSuffix:line_shown(head.lines[0])]);
    ASSERT_TRUE(line_shown(head.lines[0]).length > 5);

    _CRTextLayout *middle = layout_of(s, 140, NSLineBreakByTruncatingMiddle, 0);
    ASSERT_EQ(middle.lines.count, 1);
    _CRTextLayoutLine *line = middle.lines[0];
    ASSERT_TRUE(line.truncated && line.width <= 140 + kEps);
    NSInteger ellipsis = -1;
    for (NSUInteger k = 0; k < line.runs.count; k++) if (line.runs[k].isEllipsis) ellipsis = (NSInteger)k;
    ASSERT_TRUE(ellipsis > 0 && ellipsis < (NSInteger)line.runs.count - 1);
    NSMutableString *left = [NSMutableString string], *right = [NSMutableString string];
    for (NSUInteger k = 0; k < line.runs.count; k++) {
        if ((NSInteger)k < ellipsis) [left appendString:line.runs[k].text];
        if ((NSInteger)k > ellipsis) [right appendString:line.runs[k].text];
    }
    ASSERT_TRUE([kLong hasPrefix:left] && [kLong hasSuffix:right]);
    ASSERT_TRUE(left.length > 2 && right.length > 2);
}

static void test_textlayout_ellipsis_has_the_font_of_the_last_visible_run(void) {
    NSMutableAttributedString *s = string_of(@"aaaaaa");
    NSMutableAttributedString *big = [[NSMutableAttributedString alloc]
        initWithString:@"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
            attributes:@{ NSFontAttributeName : [NSFont boldSystemFontOfSize:22],
                          NSForegroundColorAttributeName : [NSColor redColor] }];
    [s appendAttributedString:big];
    _CRTextLayout *l = layout_of(s, 150, NSLineBreakByTruncatingTail, 0);
    _CRTextLayoutLine *line = l.lines[0];
    ASSERT_TRUE(line.truncated && line.width <= 150 + kEps);
    _CRTextLayoutRun *ellipsis = line.runs.lastObject;
    _CRTextLayoutRun *before = line.runs[line.runs.count - 2];
    ASSERT_TRUE(ellipsis.isEllipsis);
    ASSERT_DOUBLE_EQ(ellipsis.fontSize, before.fontSize, kEps);
    ASSERT_EQ(ellipsis.bold, before.bold);
    ASSERT_NSEQ(ellipsis.fontFamily, before.fontFamily);
    ASSERT_TRUE(before.fontSize > 20);  /* some of the big text is visible */
}

static void test_textlayout_clipping_does_not_shorten(void) {
    _CRTextLayout *l = layout_of(string_of(kLong), 50, NSLineBreakByClipping, 0);
    ASSERT_EQ(l.lines.count, 1);
    ASSERT_TRUE(!l.lines[0].truncated);
    ASSERT_TRUE(l.lines[0].width > 50);
    ASSERT_NSEQ(line_text(l.lines[0]), kLong);
}

static void test_textlayout_truncation_per_paragraph(void) {
    NSString *text = [NSString stringWithFormat:@"%@\nshort\n%@", kLong, kLong];
    _CRTextLayout *l = layout_of(string_of(text), 120, NSLineBreakByTruncatingTail, 0);
    ASSERT_EQ(l.lines.count, 3);
    ASSERT_TRUE(l.lines[0].truncated && !l.lines[1].truncated && l.lines[2].truncated);
    ASSERT_NSEQ(line_text(l.lines[1]), @"short");
}

static void test_textlayout_max_lines(void) {
    NSMutableAttributedString *s = string_of(kLong);
    _CRTextLayout *all = layout_of(s, 100, NSLineBreakByWordWrapping, 0);
    ASSERT_TRUE(all.lines.count > 3);
    _CRTextLayout *two = layout_of(s, 100, NSLineBreakByWordWrapping, 2);
    ASSERT_EQ(two.lines.count, 2);
    ASSERT_TRUE(!two.lines[0].truncated);
    ASSERT_TRUE(two.lines[1].truncated);
    ASSERT_TRUE(two.lines[1].runs.lastObject.isEllipsis);
    ASSERT_TRUE(two.lines[1].width <= 100 + kEps);
    ASSERT_DOUBLE_EQ(two.lines[0].width, all.lines[0].width, kEps);
    /* a text which fits in the lines is not marked */
    NSString *shortText = @"one two three";
    _CRTextLayout *fits = layout_of(string_of(shortText), 60, NSLineBreakByWordWrapping, 5);
    ASSERT_TRUE(fits.lines.count <= 5);
    for (_CRTextLayoutLine *line in fits.lines) ASSERT_TRUE(!line.truncated);
    ASSERT_EQ(layout_of(s, 100, NSLineBreakByWordWrapping, 1).lines.count, 1);
}

/* --- Characters --- */

static void test_textlayout_emoji_is_not_split(void) {
    /* 30 x U+1F600 (a surrogate pair each) */
    NSMutableString *emoji = [NSMutableString string];
    for (int i = 0; i < 30; i++) [emoji appendString:@"\U0001F600"];
    NSUInteger modes[] = { NSLineBreakByWordWrapping, NSLineBreakByCharWrapping };
    CGFloat widths[] = { 1, 30, 70 };
    for (int m = 0; m < 2; m++) {
        for (int w = 0; w < 3; w++) {
            _CRTextLayout *l = layout_of(string_of(emoji), widths[w], modes[m], 0);
            NSUInteger total = 0;
            for (_CRTextLayoutLine *line in l.lines) {
                ASSERT_TRUE(line.range.location % 2 == 0 && line.range.length % 2 == 0);
                ASSERT_TRUE(line.range.length >= 2);
                total += line.range.length;
            }
            ASSERT_EQ(total, emoji.length);
        }
    }
}

static void test_textlayout_emoji_sequences_are_not_split(void) {
    NSString *family = @"\U0001F468\u200D\U0001F469\u200D\U0001F467"; /* 8 units */
    NSString *thumb = @"\U0001F44D\U0001F3FD";                         /* a thumb and a skin tone: 4 units */
    NSString *flag = @"\U0001F1E9\U0001F1EA";                          /* two regional indicators: 4 units */
    NSString *accent = @"e\u0301";                                      /* 2 units */
    NSString *text = [NSString stringWithFormat:@"%@%@%@%@%@%@%@%@", family, thumb, flag, accent, family, flag, thumb,
                                                accent];
    /* where the clusters end */
    NSMutableArray<NSNumber *> *edges = [NSMutableArray arrayWithObject:@0];
    NSUInteger p = 0;
    NSArray<NSString *> *clusters = @[ family, thumb, flag, accent, family, flag, thumb, accent ];
    for (NSString *c in clusters) {
        p += c.length;
        [edges addObject:@(p)];
    }
    ASSERT_EQ(p, text.length);
    CGFloat widths[] = { 1, 15, 40 };
    for (int w = 0; w < 3; w++) {
        _CRTextLayout *l = layout_of(string_of(text), widths[w], NSLineBreakByCharWrapping, 0);
        for (_CRTextLayoutLine *line in l.lines) {
            ASSERT_TRUE([edges containsObject:@(line.range.location)]);
            ASSERT_TRUE([edges containsObject:@(NSMaxRange(line.range))]);
        }
    }
    /* a truncation does not cut one either */
    for (int w = 0; w < 3; w++) {
        _CRTextLayout *l = layout_of(string_of(text), widths[w] + 10, NSLineBreakByTruncatingTail, 0);
        NSString *shown = line_shown(l.lines[0]);
        ASSERT_TRUE([text hasPrefix:shown]);
        ASSERT_TRUE([edges containsObject:@(shown.length)]);
    }
}

/* --- Paragraph style --- */

static void test_textlayout_alignment(void) {
    NSString *text = @"Hi there";
    _CRTextLayout *left = layout_of(with_paragraph(text, ^(NSMutableParagraphStyle *p) { p.alignment = NSTextAlignmentLeft; }), 300, NSLineBreakByWordWrapping, 0);
    _CRTextLayout *right = layout_of(with_paragraph(text, ^(NSMutableParagraphStyle *p) { p.alignment = NSTextAlignmentRight; }), 300, NSLineBreakByWordWrapping, 0);
    _CRTextLayout *center = layout_of(with_paragraph(text, ^(NSMutableParagraphStyle *p) { p.alignment = NSTextAlignmentCenter; }), 300, NSLineBreakByWordWrapping, 0);
    _CRTextLayout *justified = layout_of(with_paragraph(text, ^(NSMutableParagraphStyle *p) { p.alignment = NSTextAlignmentJustified; }), 300, NSLineBreakByWordWrapping, 0);
    CGFloat w = left.lines[0].width;
    ASSERT_DOUBLE_EQ(left.lines[0].x, 0, kEps);
    ASSERT_DOUBLE_EQ(right.lines[0].x + right.lines[0].width, 300, kEps);
    ASSERT_DOUBLE_EQ(center.lines[0].x, (300 - w) / 2, kEps);
    ASSERT_DOUBLE_EQ(justified.lines[0].x, 0, kEps);
    ASSERT_DOUBLE_EQ(right.size.width, 300, kEps);
    /* without a width the widest line is the box */
    NSAttributedString *two = with_paragraph(@"Hi\nthere you are", ^(NSMutableParagraphStyle *p) { p.alignment = NSTextAlignmentRight; });
    _CRTextLayout *l = layout_of(two, 0, NSLineBreakByWordWrapping, 0);
    ASSERT_DOUBLE_EQ(l.lines[1].x, 0, kEps);
    ASSERT_DOUBLE_EQ(l.lines[0].x + l.lines[0].width, l.lines[1].width, kEps);
}

/* The lines of a wrapped paragraph are as wide as their box, the last one is not (measured on macOS) */
static void test_textlayout_justified_paragraph_style(void) {
    NSString *text = @"The quick brown fox jumps over the lazy dog and runs\naway";
    for (int indents = 0; indents < 2; indents++) {
        _CRTextLayout *lines[2];
        for (int i = 0; i < 2; i++) {
            lines[i] = layout_of(with_paragraph(text, ^(NSMutableParagraphStyle *p) {
                p.alignment = i ? NSTextAlignmentJustified : NSTextAlignmentLeft;
                if (!indents) return;
                p.firstLineHeadIndent = 30;
                p.headIndent = 15;
                p.tailIndent = -10;
            }), 150, NSLineBreakByWordWrapping, 0);
        }
        NSUInteger count = lines[1].lines.count;
        ASSERT_EQ(count, lines[0].lines.count);
        ASSERT_TRUE(count >= 4);
        for (NSUInteger i = 0; i < count; i++) {
            _CRTextLayoutLine *left = lines[0].lines[i], *line = lines[1].lines[i];
            ASSERT_NSEQ(line_text(line), line_text(left));
            ASSERT_DOUBLE_EQ(line.x, left.x, kEps);
            if (i + 2 < count) {
                ASSERT_DOUBLE_EQ(line.x + line.width, indents ? 140 : 150, kEps);
            } else {
                ASSERT_DOUBLE_EQ(line.width, left.width, kEps);
            }
        }
    }
    /* without a width there is nothing to fill */
    _CRTextLayout *l = layout_of(with_paragraph(@"One two\nthree four five", ^(NSMutableParagraphStyle *p) {
        p.alignment = NSTextAlignmentJustified;
    }), 0, NSLineBreakByWordWrapping, 0);
    ASSERT_DOUBLE_EQ(l.lines[0].x, 0, kEps);
    ASSERT_TRUE(l.lines[0].width < l.lines[1].width);
}

static void test_textlayout_justified_string_measures_the_width(void) {
    NSAttributedString *s = with_paragraph(kLong, ^(NSMutableParagraphStyle *p) { p.alignment = NSTextAlignmentJustified; });
    NSRect box = [s boundingRectWithSize:NSMakeSize(150, 0) options:NSStringDrawingUsesLineFragmentOrigin];
    ASSERT_DOUBLE_EQ(box.size.width, 150, 1.0);
}

static void test_textlayout_spacing(void) {
    NSAttributedString *s = with_paragraph(@"one\ntwo\nthree", ^(NSMutableParagraphStyle *p) { p.paragraphSpacing = 10; p.lineSpacing = 3; });
    _CRTextLayout *l = layout_of(s, 0, NSLineBreakByWordWrapping, 0);
    ASSERT_EQ(l.lines.count, 3);
    ASSERT_DOUBLE_EQ(l.lines[1].top - l.lines[0].top, l.lines[0].height + 10, kEps);
    ASSERT_DOUBLE_EQ(l.lines[2].top - l.lines[1].top, l.lines[1].height + 10, kEps);
    ASSERT_DOUBLE_EQ(l.size.height, 3 * l.lines[0].height + 20, kEps);

    NSAttributedString *wrapped = with_paragraph(kLong, ^(NSMutableParagraphStyle *p) { p.lineSpacing = 4; p.paragraphSpacing = 50; });
    _CRTextLayout *w = layout_of(wrapped, 120, NSLineBreakByWordWrapping, 0);
    ASSERT_TRUE(w.lines.count > 2);
    ASSERT_DOUBLE_EQ(w.lines[1].top - w.lines[0].top, w.lines[0].height + 4, kEps);
    /* no paragraph spacing behind the last paragraph */
    ASSERT_DOUBLE_EQ(w.size.height, w.lines.lastObject.top + w.lines.lastObject.height, kEps);
}

static void test_textlayout_indents(void) {
    NSAttributedString *s = with_paragraph(kLong, ^(NSMutableParagraphStyle *p) { p.firstLineHeadIndent = 30; p.headIndent = 12; p.tailIndent = -20; });
    _CRTextLayout *l = layout_of(s, 200, NSLineBreakByWordWrapping, 0);
    ASSERT_TRUE(l.lines.count > 2);
    ASSERT_DOUBLE_EQ(l.lines[0].x, 30, kEps);
    for (NSUInteger k = 0; k < l.lines.count; k++) {
        ASSERT_DOUBLE_EQ(l.lines[k].x, k == 0 ? 30 : 12, kEps);
        ASSERT_TRUE(l.lines[k].x + l.lines[k].width <= 180 + kEps);
    }
    /* a positive tail indent is the position of the right edge */
    NSAttributedString *t = with_paragraph(kLong, ^(NSMutableParagraphStyle *p) { p.tailIndent = 100; });
    for (_CRTextLayoutLine *line in layout_of(t, 300, NSLineBreakByWordWrapping, 0).lines) ASSERT_TRUE(line.width <= 100 + kEps);
}

static void test_textlayout_line_height(void) {
    CGFloat normal = layout_of(string_of(@"abc"), 0, NSLineBreakByWordWrapping, 0).lines[0].height;
    NSAttributedString *twice = with_paragraph(@"abc", ^(NSMutableParagraphStyle *p) { p.lineHeightMultiple = 2; });
    ASSERT_DOUBLE_EQ(layout_of(twice, 0, NSLineBreakByWordWrapping, 0).lines[0].height, normal * 2, kEps);
    NSAttributedString *min = with_paragraph(@"abc", ^(NSMutableParagraphStyle *p) { p.minimumLineHeight = 60; });
    ASSERT_DOUBLE_EQ(layout_of(min, 0, NSLineBreakByWordWrapping, 0).lines[0].height, 60, kEps);
    NSAttributedString *max = with_paragraph(@"abc", ^(NSMutableParagraphStyle *p) { p.maximumLineHeight = 5; });
    ASSERT_DOUBLE_EQ(layout_of(max, 0, NSLineBreakByWordWrapping, 0).lines[0].height, 5, kEps);
}

static void test_textlayout_paragraph_style_line_break_mode(void) {
    NSAttributedString *s = with_paragraph(kLong, ^(NSMutableParagraphStyle *p) { p.lineBreakMode = NSLineBreakByTruncatingTail; });
    _CRTextLayout *l = layout_of(s, 120, _CRTextLayoutParagraphLineBreakMode, 0);
    ASSERT_EQ(l.lines.count, 1);
    ASSERT_TRUE(l.lines[0].truncated);
    ASSERT_TRUE(layout_of(string_of(kLong), 120, _CRTextLayoutParagraphLineBreakMode, 0).lines.count > 1);
}

static void test_textlayout_mixed_sizes_share_a_line(void) {
    NSMutableAttributedString *s = string_of(@"small BIG small");
    [s addAttribute:NSFontAttributeName value:[NSFont systemFontOfSize:30] range:NSMakeRange(6, 3)];
    _CRTextLayout *l = layout_of(s, 0, NSLineBreakByWordWrapping, 0);
    ASSERT_EQ(l.lines.count, 1);
    ASSERT_EQ(l.lines[0].runs.count, 3);
    CGFloat small = layout_of(string_of(@"small"), 0, NSLineBreakByWordWrapping, 0).lines[0].height;
    ASSERT_TRUE(l.lines[0].height > small + 5);
    ASSERT_TRUE(l.lines[0].baseline > small * 0.5);
}

static void test_textlayout_kern_widens(void) {
    NSMutableAttributedString *s = string_of(@"abcdef");
    CGFloat plain = layout_of(s, 0, NSLineBreakByWordWrapping, 0).lines[0].width;
    [s addAttribute:NSKernAttributeName value:@4 range:NSMakeRange(0, 6)];
    CGFloat kerned = layout_of(s, 0, NSLineBreakByWordWrapping, 0).lines[0].width;
    ASSERT_TRUE(kerned > plain + 18 && kerned < plain + 30);
}

/* --- Pixels of the layout in a bitmap --- */

enum { CanvasW = 200, CanvasH = 80 };

typedef struct {
    CGContextRef context;
    uint32_t *pixels;
} Canvas;

static Canvas canvas_make(void) {
    Canvas c;
    c.pixels = calloc((size_t)CanvasW * CanvasH, 4);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    c.context = CGBitmapContextCreate(c.pixels, CanvasW, CanvasH, 8, CanvasW * 4, space,
                                      (uint32_t)kCGImageAlphaNoneSkipFirst | (uint32_t)kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    CGContextSetRGBFillColor(c.context, 1, 1, 1, 1);
    CGContextFillRect(c.context, CGRectMake(0, 0, CanvasW, CanvasH));
    CGContextTranslateCTM(c.context, 0, CanvasH);
    CGContextScaleCTM(c.context, 1, -1);
    return c;
}

static void canvas_free(Canvas c) {
    CGContextRelease(c.context);
    free(c.pixels);
}

static uint32_t canvas_pixel(Canvas c, int x, int y) {
    if (x < 0 || y < 0 || x >= CanvasW || y >= CanvasH) return 0xffffff;
    return c.pixels[(size_t)y * CanvasW + (size_t)x] & 0xffffff;
}

static int is_ink(uint32_t p) {
    return ((p >> 16) & 255) < 128 || ((p >> 8) & 255) < 128 || (p & 255) < 128;
}

/* The lowest row with ink in the columns [x0, x1), -1 for none */
static int ink_bottom(Canvas c, int x0, int x1) {
    int bottom = -1;
    for (int y = 0; y < CanvasH; y++) {
        for (int x = x0; x < x1; x++) {
            if (is_ink(canvas_pixel(c, x, y))) bottom = y;
        }
    }
    return bottom;
}

static void test_textlayout_baselines_of_mixed_runs_agree(void) {
    NSMutableAttributedString *s = string_of(@"xxxx");
    [s addAttribute:NSFontAttributeName value:[NSFont boldSystemFontOfSize:32] range:NSMakeRange(2, 2)];
    _CRTextLayout *l = layout_of(s, 0, NSLineBreakByWordWrapping, 0);
    ASSERT_EQ(l.lines[0].runs.count, 2);
    Canvas c = canvas_make();
    [l drawAtPoint:NSMakePoint(10, 10) inContext:c.context];
    _CRTextLayoutRun *a = l.lines[0].runs[0], *b = l.lines[0].runs[1];
    int split = 10 + (int)ceil(b.x - 0.5);
    int bottomSmall = ink_bottom(c, 10, split - 1);
    int bottomBig = ink_bottom(c, split + 1, 10 + (int)ceil(l.lines[0].width));
    canvas_free(c);
    (void)a;
    int expected = (int)(10 + l.lines[0].baseline) - 1;
    ASSERT_EQ(bottomSmall, expected);
    ASSERT_EQ(bottomBig, expected);
}

static void test_textlayout_baseline_offset_moves_a_run(void) {
    NSMutableAttributedString *s = string_of(@"xxxx");
    [s addAttribute:NSBaselineOffsetAttributeName value:@8 range:NSMakeRange(2, 2)];
    _CRTextLayout *l = layout_of(s, 0, NSLineBreakByWordWrapping, 0);
    ASSERT_EQ(l.lines[0].runs.count, 2);
    _CRTextLayout *flat = layout_of(string_of(@"xxxx"), 0, NSLineBreakByWordWrapping, 0);
    ASSERT_TRUE(l.lines[0].height >= flat.lines[0].height + 7);
    Canvas c = canvas_make();
    [l drawAtPoint:NSMakePoint(10, 10) inContext:c.context];
    int split = 10 + (int)ceil(l.lines[0].runs[1].x) ;
    int left = ink_bottom(c, 10, split - 1);
    int right = ink_bottom(c, split + 1, 10 + (int)ceil(l.lines[0].width));
    canvas_free(c);
    ASSERT_EQ(left, (int)(10 + l.lines[0].baseline) - 1);
    ASSERT_EQ(right, left - 8);
}

static void test_textlayout_underline_and_background_are_drawn(void) {
    NSMutableAttributedString *plain = string_of(@"xxxxxx");
    Canvas c = canvas_make();
    [layout_of(plain, 0, NSLineBreakByWordWrapping, 0) drawAtPoint:NSMakePoint(10, 10) inContext:c.context];
    int plainBottom = ink_bottom(c, 0, CanvasW);
    canvas_free(c);

    NSMutableAttributedString *under = string_of(@"xxxxxx");
    [under addAttribute:NSUnderlineStyleAttributeName value:@(NSUnderlineStyleSingle) range:NSMakeRange(2, 3)];
    c = canvas_make();
    [layout_of(under, 0, NSLineBreakByWordWrapping, 0) drawAtPoint:NSMakePoint(10, 10) inContext:c.context];
    int underBottom = ink_bottom(c, 0, CanvasW);
    canvas_free(c);
    ASSERT_TRUE(underBottom > plainBottom);

    NSMutableAttributedString *back = string_of(@"xxxxxx");
    [back addAttribute:NSBackgroundColorAttributeName value:[NSColor colorWithRed:1 green:1 blue:0 alpha:1] range:NSMakeRange(0, 6)];
    c = canvas_make();
    [layout_of(back, 0, NSLineBreakByWordWrapping, 0) drawAtPoint:NSMakePoint(10, 10) inContext:c.context];
    int yellow = 0;
    for (int y = 0; y < CanvasH; y++) {
        for (int x = 0; x < CanvasW; x++) if (canvas_pixel(c, x, y) == 0xffff00) yellow++;
    }
    canvas_free(c);
    ASSERT_TRUE(yellow > 100);
}

static void test_textlayout_clipping_clips_the_drawing(void) {
    NSMutableAttributedString *s = string_of(kLong);
    _CRTextLayout *l = layout_of(s, 40, NSLineBreakByClipping, 0);
    Canvas c = canvas_make();
    [l drawAtPoint:NSMakePoint(10, 10) inContext:c.context];
    int right = 0;
    for (int y = 0; y < CanvasH; y++) {
        for (int x = 0; x < CanvasW; x++) if (is_ink(canvas_pixel(c, x, y))) right = x > right ? x : right;
    }
    canvas_free(c);
    ASSERT_TRUE(right > 20 && right < 10 + 40);
}

/* --- NSAttributedString and NSString drawing: pixels of a view --- */

@interface TLView : NSView
@property (nonatomic, strong) NSAttributedString *attributed;
@property (nonatomic, copy) NSString *plain;
@property (nonatomic, copy) NSDictionary *attributes;
@property (nonatomic) NSRect textRect;
@end

@implementation TLView
- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor whiteColor] setFill];
    [NSBezierPath fillRect:self.bounds];
    if (self.attributed) [self.attributed drawInRect:self.textRect];
    if (self.plain) [self.plain drawInRect:self.textRect withAttributes:self.attributes];
}
@end

static void pump(void) {
#ifdef _WIN32
    _CRPlatformPumpMainLoop(50);
#else
    for (int i = 0; i < 40; i++) {
        while (g_main_context_pending(NULL)) g_main_context_iteration(NULL, FALSE);
        g_usleep(1000);
    }
#endif
}

static CRRender render_text(TLView *view) {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:view.frame
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    [window.contentView addSubview:view];
    [window makeKeyAndOrderFront:nil];
    pump();
    [view setNeedsDisplay:YES];
    pump();
    CRRender r = render_view(window.contentView);
    [window close];
    return r;
}

static BOOL is_red(unsigned p) {
    return ((p >> 16) & 255) > 200 && ((p >> 8) & 255) < 90 && (p & 255) < 90;
}

static BOOL is_blue(unsigned p) {
    return (p & 255) > 200 && ((p >> 16) & 255) < 90 && ((p >> 8) & 255) < 90;
}

static BOOL is_dark(unsigned p) {
    return ((p >> 16) & 255) < 90 && ((p >> 8) & 255) < 90 && (p & 255) < 90;
}

typedef struct {
    int count;
    int minX, maxX, minY, maxY;
} Spread;

static Spread spread_of(CRRender r, BOOL (*match)(unsigned)) {
    Spread s = { 0, 100000, -1, 100000, -1 };
    for (int y = 0; y < r.height; y++) {
        for (int x = 0; x < r.width; x++) {
            if (!match(render_pixel(r, x, y))) continue;
            s.count++;
            if (x < s.minX) s.minX = x;
            if (x > s.maxX) s.maxX = x;
            if (y < s.minY) s.minY = y;
            if (y > s.maxY) s.maxY = y;
        }
    }
    return s;
}

static NSDictionary *colour_attributes(NSColor *colour, BOOL bold) {
    return @{ NSFontAttributeName : bold ? [NSFont boldSystemFontOfSize:20] : [NSFont systemFontOfSize:20],
              NSForegroundColorAttributeName : colour };
}

static NSAttributedString *red_and_blue(void) {
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] init];
    [s appendAttributedString:[[NSAttributedString alloc] initWithString:@"RedRed " attributes:colour_attributes([NSColor redColor], YES)]];
    [s appendAttributedString:[[NSAttributedString alloc] initWithString:@"BlueBlue" attributes:colour_attributes([NSColor blueColor], YES)]];
    return s;
}

static void test_textlayout_draw_two_colours_in_order(void) {
    TLView *view = [[TLView alloc] initWithFrame:NSMakeRect(0, 0, 300, 40)];
    view.attributed = red_and_blue();
    view.textRect = NSMakeRect(6, 4, 288, 32);
    CRRender r = render_text(view);
    Spread red = spread_of(r, is_red), blue = spread_of(r, is_blue);
    render_free(r);
    ASSERT_TRUE(red.count > 20);
    ASSERT_TRUE(blue.count > 20);
    ASSERT_TRUE(red.minX >= 6);
    ASSERT_TRUE(red.maxX < blue.minX);   /* left to right, in the order of the runs */
    ASSERT_TRUE(blue.maxX < 6 + 288);
    /* the text of both is on the same line */
    ASSERT_TRUE(abs(red.maxY - blue.maxY) <= 6 && abs(red.minY - blue.minY) <= 6);
}

static void test_textlayout_draw_two_colours_after_a_plain_run(void) {
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:@"Plain " attributes:colour_attributes([NSColor blackColor], NO)];
    [s appendAttributedString:red_and_blue()];
    TLView *view = [[TLView alloc] initWithFrame:NSMakeRect(0, 0, 400, 40)];
    view.attributed = s;
    view.textRect = NSMakeRect(4, 4, 392, 32);
    CRRender r = render_text(view);
    Spread dark = spread_of(r, is_dark), red = spread_of(r, is_red), blue = spread_of(r, is_blue);
    render_free(r);
    ASSERT_TRUE(dark.count > 20 && red.count > 20 && blue.count > 20);
    ASSERT_TRUE(dark.maxX < red.minX && red.maxX < blue.minX);
}

static void test_textlayout_draw_truncates_in_the_rect(void) {
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithAttributedString:red_and_blue()];
    [s appendAttributedString:[[NSAttributedString alloc] initWithString:@" and a lot of more text which does not fit" attributes:colour_attributes([NSColor blueColor], YES)]];
    TLView *view = [[TLView alloc] initWithFrame:NSMakeRect(0, 0, 300, 40)];
    view.attributed = s;
    view.textRect = NSMakeRect(6, 4, 200, 32);
    CRRender r = render_text(view);
    Spread red = spread_of(r, is_red), blue = spread_of(r, is_blue);
    /* nothing to the right of the rectangle: the last 94 columns are white */
    int stray = 0;
    for (int y = 0; y < r.height; y++) {
        for (int x = 6 + 200 + 1; x < r.width; x++) if (render_pixel(r, x, y) != 0xffffff) stray++;
    }
    render_free(r);
    ASSERT_TRUE(red.count > 20 && blue.count > 20);
    ASSERT_EQ(stray, 0);
    ASSERT_TRUE(blue.maxX <= 6 + 200);
}

static void test_textlayout_draw_wraps_with_a_wrapping_paragraph_style(void) {
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithAttributedString:red_and_blue()];
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.lineBreakMode = NSLineBreakByWordWrapping;
    [s addAttribute:NSParagraphStyleAttributeName value:style range:NSMakeRange(0, s.length)];
    TLView *view = [[TLView alloc] initWithFrame:NSMakeRect(0, 0, 130, 80)];
    view.attributed = s;
    view.textRect = NSMakeRect(4, 4, 122, 72);
    CRRender r = render_text(view);
    Spread red = spread_of(r, is_red), blue = spread_of(r, is_blue);
    render_free(r);
    ASSERT_TRUE(red.count > 20 && blue.count > 20);
    ASSERT_TRUE(blue.minY > red.maxY - 4);  /* the blue word is on the next line */
    ASSERT_TRUE(blue.maxX <= 4 + 122);
}

static void test_textlayout_draw_right_aligned_runs(void) {
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithAttributedString:red_and_blue()];
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.alignment = NSTextAlignmentRight;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    [s addAttribute:NSParagraphStyleAttributeName value:style range:NSMakeRange(0, s.length)];
    TLView *view = [[TLView alloc] initWithFrame:NSMakeRect(0, 0, 400, 40)];
    view.attributed = s;
    view.textRect = NSMakeRect(0, 4, 400, 32);
    CRRender r = render_text(view);
    Spread red = spread_of(r, is_red), blue = spread_of(r, is_blue);
    render_free(r);
    ASSERT_TRUE(red.count > 20 && blue.count > 20);
    ASSERT_TRUE(red.maxX < blue.minX);
    ASSERT_TRUE(blue.maxX > 400 - 14 && blue.maxX < 400);
    ASSERT_TRUE(red.minX > 150);
}

static void test_textlayout_nsstring_draws_an_underline(void) {
    NSDictionary *plain = colour_attributes([NSColor blackColor], NO);
    NSMutableDictionary *under = [plain mutableCopy];
    under[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle);
    TLView *view = [[TLView alloc] initWithFrame:NSMakeRect(0, 0, 200, 40)];
    view.plain = @"xxxxxxxx";
    view.attributes = plain;
    view.textRect = NSMakeRect(4, 4, 190, 32);
    CRRender a = render_text(view);
    Spread flat = spread_of(a, is_dark);
    render_free(a);
    TLView *view2 = [[TLView alloc] initWithFrame:NSMakeRect(0, 0, 200, 40)];
    view2.plain = @"xxxxxxxx";
    view2.attributes = under;
    view2.textRect = NSMakeRect(4, 4, 190, 32);
    CRRender b = render_text(view2);
    Spread line = spread_of(b, is_dark);
    render_free(b);
    ASSERT_TRUE(flat.count > 20);
    ASSERT_TRUE(line.count > flat.count);
    ASSERT_TRUE(line.maxY > flat.maxY);
}

static void test_textlayout_one_run_is_drawn_as_before(void) {
    /* the attributed string of one run and the NSString with its attributes: the same pixels */
    NSDictionary *attrs = colour_attributes([NSColor redColor], NO);
    TLView *a = [[TLView alloc] initWithFrame:NSMakeRect(0, 0, 220, 40)];
    a.attributed = [[NSAttributedString alloc] initWithString:@"Single run text" attributes:attrs];
    a.textRect = NSMakeRect(5, 4, 200, 32);
    TLView *b = [[TLView alloc] initWithFrame:NSMakeRect(0, 0, 220, 40)];
    b.plain = @"Single run text";
    b.attributes = attrs;
    b.textRect = NSMakeRect(5, 4, 200, 32);
    CRRender ra = render_text(a), rb = render_text(b);
    int differing = 0, ink = 0;
    for (int y = 0; y < ra.height; y++) {
        for (int x = 0; x < ra.width; x++) {
            if (render_pixel(ra, x, y) != render_pixel(rb, x, y)) differing++;
            if (render_pixel(ra, x, y) != 0xffffff) ink++;
        }
    }
    ASSERT_TRUE(ra.width == rb.width && ra.height == rb.height);
    render_free(ra);
    render_free(rb);
    ASSERT_TRUE(ink > 50);
    ASSERT_EQ(differing, 0);
}

/* As AppKit: a string drawn in a rectangle without a paragraph style is wrapped at word boundaries (the default
   paragraph style); one whose style truncates the tail stays on one line; one which fits is drawn as before */
static void test_nsstring_in_a_rect_wraps_by_default(void) {
    NSString *text = @"Wrapped words go on the next lines";
    NSDictionary *plain = colour_attributes([NSColor redColor], NO);
    TLView *wrapped = [[TLView alloc] initWithFrame:NSMakeRect(0, 0, 140, 120)];
    wrapped.plain = text;
    wrapped.attributes = plain;
    wrapped.textRect = NSMakeRect(4, 4, 132, 112);
    CRRender r = render_text(wrapped);
    Spread lines = spread_of(r, is_red);
    render_free(r);
    ASSERT_TRUE(lines.count > 50);
    ASSERT_TRUE(lines.maxY - lines.minY > 50); /* three lines or more of a 20 pt font */
    ASSERT_TRUE(lines.maxX <= 4 + 132);

    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSMutableDictionary *truncating = [plain mutableCopy];
    truncating[NSParagraphStyleAttributeName] = style;
    TLView *one = [[TLView alloc] initWithFrame:NSMakeRect(0, 0, 140, 120)];
    one.plain = text;
    one.attributes = truncating;
    one.textRect = NSMakeRect(4, 4, 132, 112);
    r = render_text(one);
    Spread line = spread_of(r, is_red);
    render_free(r);
    ASSERT_TRUE(line.count > 50);
    ASSERT_TRUE(line.maxY - line.minY < 30);
}

/* --- Where a line of text goes in a rectangle which is higher --- */

/* The first and the last row with ink of a text in a rectangle, from the top edge of the canvas in pixels. The rectangle
   is given from the top, for a view which is flipped or not, drawn at a scale of the screen. */
static NSRange ink_rows(NSAttributedString *s, CGFloat top, CGFloat height, BOOL flipped, CGFloat scale) {
    Canvas c = canvas_make();
    CGContextScaleCTM(c.context, scale, scale);
    CGFloat viewHeight = 40;
    _CRGraphicsContextPush(c.context, viewHeight, flipped);
    [s drawInRect:NSMakeRect(4, flipped ? top : viewHeight - top - height, 120, height)];
    _CRGraphicsContextPop();
    int first = -1, last = -1;
    for (int y = 0; y < CanvasH; y++) {
        for (int x = 0; x < CanvasW; x++) {
            if (!is_ink(canvas_pixel(c, x, y))) continue;
            if (first < 0) first = y;
            last = y;
        }
    }
    canvas_free(c);
    return first < 0 ? NSMakeRange(0, 0) : NSMakeRange((NSUInteger)first, (NSUInteger)(last - first + 1));
}

/* One line in the system font, of one run or of two */
static NSAttributedString *line_of_size(CGFloat size, BOOL twoRuns) {
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSDictionary *attrs = @{ NSFontAttributeName : [NSFont systemFontOfSize:size],
                             NSForegroundColorAttributeName : [NSColor blackColor],
                             NSParagraphStyleAttributeName : style };
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:@"DHEDHE" attributes:attrs];
    if (twoRuns) [s addAttribute:NSForegroundColorAttributeName value:[NSColor redColor] range:NSMakeRange(3, 3)];
    return s;
}

/* As in AppKit, a line starts at the top of a rectangle which has more room than for one line: the letters are where they
   are in a rectangle as high as the line. (The rectangle is that of a title in a header of 23 points.) */
static void test_a_line_starts_at_the_top_of_a_higher_rect(void) {
    const CGFloat scales[] = { 1, 1.25, 1.5 };
    for (int i = 0; i < 12; i++) {
        BOOL flipped = i % 2, twoRuns = i / 2 % 2;
        CGFloat scale = scales[i / 4];
        NSAttributedString *s = line_of_size(11, twoRuns);
        NSRange line = ink_rows(s, 4, s.size.height, flipped, scale);
        NSRange higher = ink_rows(s, 4, 21, flipped, scale);
        ASSERT_TRUE(line.length > 5);
        ASSERT_EQ(higher.location, line.location);
        ASSERT_EQ(higher.length, line.length);
    }
}

/* Unlike in AppKit, a line is centred in a row which is about as high: 18 points for the system font of 13 */
static void test_a_line_is_centred_in_a_row(void) {
    const CGFloat scales[] = { 1, 1.25, 1.5 };
    for (int i = 0; i < 12; i++) {
        BOOL flipped = i % 2, twoRuns = i / 2 % 2;
        CGFloat scale = scales[i / 4];
        NSAttributedString *s = line_of_size(13, twoRuns);
        CGFloat height = s.size.height;
        NSRange centred = ink_rows(s, 4 + MAX(0, floor((18 - height) / 2)), height, flipped, scale);
        NSRange row = ink_rows(s, 4, 18, flipped, scale);
        ASSERT_TRUE(centred.length > 5);
        ASSERT_EQ(row.location, centred.location);
        ASSERT_EQ(row.length, centred.length);
    }
}

/* --- The fill and the stroke colour after the text: the expected values are those of macOS --- */

enum { AfterRed = 0xff0000, AfterGreen = 0x00ff00, AfterBlue = 0x0000ff, AfterMagenta = 0xff00ff, AfterBlack = 0 };

static NSColor *after_colour(unsigned rgb) {
    return [NSColor colorWithDeviceRed:((rgb >> 16) & 255) / 255.0 green:((rgb >> 8) & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1];
}

static const NSRect kAfterRect = { { 4, 24 }, { 120, 32 } };

/* Draws text (or something else) in the left part of the canvas with a green fill and a blue stroke colour. Then four bars,
   10 wide and 60 high, are drawn right of it with the colours which are there: a filled and a stroked one with CoreGraphics
   and with NSBezierPath. The stroked one of CoreGraphics has the line width from before the text, and a clip or a transform
   which the text left would move or cut the bars. Whether they have the colours, in a context with y pointing up and in one
   with y pointing down. */
static BOOL leaves(const char *what, unsigned fill, unsigned stroke, void (^draw)(void)) {
    BOOL ok = YES;
    for (int flipped = 0; flipped < 2; flipped++) {
        Canvas c = canvas_make();
        CGContextRef cg = c.context;
        _CRGraphicsContextPush(cg, CanvasH, flipped);
        [after_colour(AfterGreen) setFill];
        [after_colour(AfterBlue) setStroke];
        CGContextSetRGBFillColor(cg, 0, 1, 0, 1);
        CGContextSetRGBStrokeColor(cg, 0, 0, 1, 1);
        CGContextSetLineWidth(cg, 10);
        draw();
        CGContextFillRect(cg, CGRectMake(130, 10, 10, 60));
        CGContextBeginPath(cg);
        CGContextMoveToPoint(cg, 150, 10);
        CGContextAddLineToPoint(cg, 150, 70);
        CGContextStrokePath(cg);
        [NSBezierPath fillRect:NSMakeRect(160, 10, 10, 60)];
        NSBezierPath *path = [NSBezierPath bezierPath];
        path.lineWidth = 10;
        [path moveToPoint:NSMakePoint(180, 10)];
        [path lineToPoint:NSMakePoint(180, 70)];
        [path stroke];
        _CRGraphicsContextPop();
        for (int bar = 0; bar < 4; bar++) {
            unsigned expected = bar % 2 ? stroke : fill;
            for (int corner = 0; corner < 4; corner++) {
                int x = 130 + bar * 15 + (corner & 1 ? 8 : 1), y = corner & 2 ? 68 : 11;
                unsigned p = canvas_pixel(c, x, y);
                if (render_colour_distance(p, expected) <= 6) continue;
                fprintf(stderr, "  %s, %s: the %s bar of %s is %06x at %d %d, expected %06x\n", what,
                        flipped ? "flipped" : "not flipped", bar % 2 ? "stroked" : "filled",
                        bar < 2 ? "CoreGraphics" : "NSBezierPath", p, x, y, expected);
                ok = NO;
                break;
            }
        }
        canvas_free(c);
    }
    return ok;
}

/* The pieces of a string and their colours (NSNull: no colour attribute) */
static NSMutableAttributedString *coloured(NSUInteger mode, NSArray *pieces) {
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] init];
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.lineBreakMode = mode;
    for (NSUInteger i = 0; i < pieces.count; i += 2) {
        NSMutableDictionary *attributes = [@{ NSFontAttributeName : [NSFont systemFontOfSize:13],
                                              NSParagraphStyleAttributeName : style } mutableCopy];
        if (pieces[i + 1] != [NSNull null]) attributes[NSForegroundColorAttributeName] = pieces[i + 1];
        [s appendAttributedString:[[NSAttributedString alloc] initWithString:pieces[i] attributes:attributes]];
    }
    return s;
}

#define ASSERT_LEAVES(what, fill, stroke, ...) ASSERT_TRUE(leaves(what, fill, stroke, ^{ __VA_ARGS__; }))
/* The string in a rectangle and at a point */
#define ASSERT_STRING_LEAVES(what, fill, stroke, string) do { \
    NSAttributedString *_s = (string); \
    ASSERT_LEAVES(what " in a rectangle", fill, stroke, [_s drawInRect:kAfterRect]); \
    ASSERT_LEAVES(what " at a point", fill, stroke, [_s drawAtPoint:kAfterRect.origin]); \
} while (0)

static void test_text_leaves_its_colour_in_the_context(void) {
    NSColor *red = after_colour(AfterRed);
    NSDictionary *attrs = @{ NSForegroundColorAttributeName : red };
    ASSERT_LEAVES("nothing", AfterGreen, AfterBlue, (void)0);
    ASSERT_LEAVES("red in a rectangle", AfterRed, AfterRed, [@"Text" drawInRect:kAfterRect withAttributes:attrs]);
    ASSERT_LEAVES("red at a point", AfterRed, AfterRed, [@"Text" drawAtPoint:kAfterRect.origin withAttributes:attrs]);
    ASSERT_LEAVES("no attributes in a rectangle", AfterBlack, AfterBlack, [@"Text" drawInRect:kAfterRect withAttributes:nil]);
    ASSERT_LEAVES("no attributes at a point", AfterBlack, AfterBlack, [@"Text" drawAtPoint:kAfterRect.origin withAttributes:nil]);
    ASSERT_LEAVES("a space", AfterRed, AfterRed, [@" " drawInRect:kAfterRect withAttributes:attrs]);
    ASSERT_LEAVES("outside of the clip", AfterRed, AfterRed, [@"Text" drawInRect:NSMakeRect(0, 5000, 100, 20) withAttributes:attrs]);
    NSDictionary *half = @{ NSForegroundColorAttributeName : [red colorWithAlphaComponent:0.5] };
    ASSERT_LEAVES("half transparent", 0xff8080, 0xff8080, [@"Text" drawInRect:kAfterRect withAttributes:half]);
    ASSERT_STRING_LEAVES("attributed, red", AfterRed, AfterRed, coloured(NSLineBreakByWordWrapping, @[ @"Text", red ]));
    ASSERT_STRING_LEAVES("attributed, no colour", AfterBlack, AfterBlack, coloured(NSLineBreakByWordWrapping, @[ @"Text", [NSNull null] ]));
}

static void test_text_which_draws_nothing_leaves_the_colours(void) {
    NSDictionary *attrs = @{ NSForegroundColorAttributeName : after_colour(AfterRed) };
    ASSERT_LEAVES("empty in a rectangle", AfterGreen, AfterBlue, [@"" drawInRect:kAfterRect withAttributes:attrs]);
    ASSERT_LEAVES("empty at a point", AfterGreen, AfterBlue, [@"" drawAtPoint:kAfterRect.origin withAttributes:attrs]);
    ASSERT_STRING_LEAVES("attributed, empty", AfterGreen, AfterBlue, coloured(NSLineBreakByWordWrapping, @[]));
    ASSERT_LEAVES("a newline", AfterGreen, AfterBlue, [@"\n" drawInRect:kAfterRect withAttributes:attrs]);
    ASSERT_LEAVES("no width", AfterGreen, AfterBlue, [@"Text" drawInRect:NSMakeRect(4, 24, 0, 20) withAttributes:attrs]);
    ASSERT_LEAVES("no height", AfterGreen, AfterBlue, [@"Text" drawInRect:NSMakeRect(4, 24, 100, 0) withAttributes:attrs]);
}

static void test_text_of_several_runs_leaves_the_colour_of_the_last(void) {
    NSColor *red = after_colour(AfterRed), *magenta = after_colour(AfterMagenta);
    NSNull *none = [NSNull null];
    NSUInteger wrap = NSLineBreakByWordWrapping;
    ASSERT_STRING_LEAVES("red, magenta", AfterMagenta, AfterMagenta, coloured(wrap, @[ @"red ", red, @"mag", magenta ]));
    ASSERT_STRING_LEAVES("none, red", AfterRed, AfterRed, coloured(wrap, @[ @"none ", none, @"red", red ]));
    /* a run without a colour attribute is filled with black, and says nothing about the stroke colour */
    ASSERT_STRING_LEAVES("red, none", AfterBlack, AfterRed, coloured(wrap, @[ @"red ", red, @"none", none ]));
    ASSERT_STRING_LEAVES("red, magenta, none", AfterBlack, AfterMagenta,
                         coloured(wrap, @[ @"red ", red, @"mag ", magenta, @"none", none ]));
    ASSERT_STRING_LEAVES("red, a magenta space", AfterMagenta, AfterMagenta, coloured(wrap, @[ @"red", red, @" ", magenta ]));
    ASSERT_STRING_LEAVES("a red and a magenta line", AfterMagenta, AfterMagenta, coloured(wrap, @[ @"red\n", red, @"mag", magenta ]));
    /* the second line does not show */
    NSAttributedString *lines = coloured(wrap, @[ @"red\n", red, @"mag", magenta ]);
    ASSERT_LEAVES("a red line, no room for the magenta one", AfterRed, AfterRed,
                  [lines drawInRect:NSMakeRect(4, 24, 120, floor(lines.size.height / 2))]);
}

static void test_cut_text_leaves_the_colour_of_what_shows(void) {
    NSColor *red = after_colour(AfterRed), *magenta = after_colour(AfterMagenta);
    NSUInteger head = NSLineBreakByTruncatingHead, middle = NSLineBreakByTruncatingMiddle, tail = NSLineBreakByTruncatingTail;
    ASSERT_LEAVES("tail", AfterRed, AfterRed, [coloured(tail, @[ kLong, red ]) drawInRect:kAfterRect]);
    ASSERT_LEAVES("tail, magenta end", AfterRed, AfterRed, [coloured(tail, @[ kLong, red, @"end", magenta ]) drawInRect:kAfterRect]);
    ASSERT_LEAVES("tail, uncoloured end", AfterRed, AfterRed,
                  [coloured(tail, @[ kLong, red, @"end", [NSNull null] ]) drawInRect:kAfterRect]);
    ASSERT_LEAVES("tail, magenta from the third letter", AfterMagenta, AfterMagenta,
                  [coloured(tail, @[ @"A l", red, kLong, magenta ]) drawInRect:kAfterRect]);
    ASSERT_LEAVES("head, magenta start", AfterRed, AfterRed, [coloured(head, @[ @"start ", magenta, kLong, red ]) drawInRect:kAfterRect]);
    ASSERT_LEAVES("head, magenta end", AfterMagenta, AfterMagenta, [coloured(head, @[ kLong, red, @"end", magenta ]) drawInRect:kAfterRect]);
    ASSERT_LEAVES("middle, magenta in the middle", AfterRed, AfterRed,
                  [coloured(middle, @[ @"start", red, kLong, magenta, @"end", red ]) drawInRect:kAfterRect]);
    /* AppKit clips this one, and restores the state from before the clip */
    ASSERT_LEAVES("clipped", AfterGreen, AfterBlue,
                  [coloured(NSLineBreakByClipping, @[ kLong, red, @"end", magenta ]) drawInRect:kAfterRect]);
    ASSERT_LEAVES("clipping, but it fits", AfterRed, AfterRed, [coloured(NSLineBreakByClipping, @[ @"Text", red ]) drawInRect:kAfterRect]);
}

/* The colours of a background and of lines do not stay, only that of the text */
static void test_decorated_text_leaves_the_colour_of_the_text(void) {
    NSColor *red = after_colour(AfterRed), *cyan = after_colour(0x00ffff);
    NSDictionary *decorations[] = {
        @{ NSBackgroundColorAttributeName : cyan }, @{ NSUnderlineStyleAttributeName : @1 },
        @{ NSStrikethroughStyleAttributeName : @1 }, @{ NSKernAttributeName : @3 }, @{ NSObliquenessAttributeName : @0.3 },
        @{ NSBaselineOffsetAttributeName : @3 },
    };
    for (size_t i = 0; i < sizeof(decorations) / sizeof(decorations[0]); i++) {
        NSMutableDictionary *attrs = [decorations[i] mutableCopy];
        attrs[NSForegroundColorAttributeName] = red;
        const char *what = [decorations[i].allKeys[0] UTF8String];
        ASSERT_LEAVES(what, AfterRed, AfterRed, [@"Text" drawInRect:kAfterRect withAttributes:attrs]);
        ASSERT_LEAVES(what, AfterRed, AfterRed, [@"Text" drawAtPoint:kAfterRect.origin withAttributes:attrs]);
    }
}

/* A semantic colour is left as setting it would */
static void test_text_leaves_a_semantic_colour(void) {
    render_prepare_colours();
    NSString *looks[] = { NSAppearanceNameAqua, NSAppearanceNameDarkAqua };
    for (int i = 0; i < 2; i++) {
        NSApp.appearance = [NSAppearance appearanceNamed:looks[i]];
        NSColor *label = [NSColor labelColor];
        double alpha = label.alphaComponent;
        double parts[3] = { label.redComponent, label.greenComponent, label.blueComponent };
        unsigned seen = 0; /* on the white canvas */
        for (int k = 0; k < 3; k++) seen = seen << 8 | (unsigned)lround((parts[k] * alpha + 1 - alpha) * 255);
        BOOL ok = leaves("label colour", seen, seen, ^{
            [@"Text" drawInRect:kAfterRect withAttributes:@{ NSForegroundColorAttributeName : label }];
        }) && leaves("no colour", AfterBlack, AfterBlack, ^{
            [@"Text" drawInRect:kAfterRect withAttributes:nil];
        });
        NSApp.appearance = nil;
        ASSERT_TRUE(ok);
    }
}

/* The graphics state around the text is restored with the colours from before */
static void test_the_colour_of_a_text_ends_with_the_saved_state(void) {
    ASSERT_LEAVES("saved and restored", AfterGreen, AfterBlue,
                  [NSGraphicsContext saveGraphicsState];
                  [@"Text" drawInRect:kAfterRect withAttributes:@{ NSForegroundColorAttributeName : after_colour(AfterRed) }];
                  [NSGraphicsContext restoreGraphicsState]);
}

/* --- The colours of NSColor and of CoreGraphics are the same two; the expected values are those of macOS --- */

static CGContextRef current_cg(void) {
    return [NSGraphicsContext currentContext].CGContext;
}

static void test_either_api_sets_the_colours_of_both(void) {
    NSColor *red = after_colour(AfterRed);
    ASSERT_LEAVES("NSColor, both", AfterRed, AfterRed, [red set]);
    ASSERT_LEAVES("NSColor, fill", AfterRed, AfterBlue, [red setFill]);
    ASSERT_LEAVES("NSColor, stroke", AfterGreen, AfterRed, [red setStroke]);
    ASSERT_LEAVES("CoreGraphics, fill", AfterRed, AfterBlue, CGContextSetRGBFillColor(current_cg(), 1, 0, 0, 1));
    ASSERT_LEAVES("CoreGraphics, stroke", AfterGreen, AfterRed, CGContextSetRGBStrokeColor(current_cg(), 1, 0, 0, 1));
    ASSERT_LEAVES("NSColor, then CoreGraphics", AfterMagenta, AfterRed, [red set]; CGContextSetRGBFillColor(current_cg(), 1, 0, 1, 1));
    ASSERT_LEAVES("CoreGraphics, then NSColor", AfterRed, AfterMagenta,
                  CGContextSetRGBFillColor(current_cg(), 0, 0, 0, 1);
                  CGContextSetRGBStrokeColor(current_cg(), 1, 0, 1, 1);
                  [red setFill]);
    ASSERT_LEAVES("half of the alpha", 0xff8080, 0xff8080, [red set]; CGContextSetAlpha(current_cg(), 0.5));
}

static void test_either_api_restores_the_colours_of_both(void) {
    NSColor *red = after_colour(AfterRed);
    ASSERT_LEAVES("CGContextRestoreGState", AfterGreen, AfterBlue,
                  CGContextSaveGState(current_cg());
                  [red set];
                  CGContextRestoreGState(current_cg()));
    ASSERT_LEAVES("restoreGraphicsState", AfterGreen, AfterBlue,
                  [NSGraphicsContext saveGraphicsState];
                  CGContextSetRGBFillColor(current_cg(), 1, 0, 0, 1);
                  CGContextSetRGBStrokeColor(current_cg(), 1, 0, 0, 1);
                  [NSGraphicsContext restoreGraphicsState]);
    ASSERT_LEAVES("saved with one, restored with the other", AfterGreen, AfterBlue,
                  CGContextSaveGState(current_cg());
                  [red set];
                  [NSGraphicsContext restoreGraphicsState]);
}

static void test_the_colours_of_deeply_nested_states(void) {
    NSColor *magenta = after_colour(AfterMagenta);
    ASSERT_LEAVES("20 of 100 restored", 0xcc0000, 0xcc0000,
                  for (int i = 0; i < 100; i++) {
                      [after_colour((unsigned)lround(i / 100.0 * 255) << 16) set];
                      [NSGraphicsContext saveGraphicsState];
                  }
                  [magenta set];
                  for (int i = 0; i < 20; i++) [NSGraphicsContext restoreGraphicsState]);
    ASSERT_LEAVES("100 of 100 restored", AfterGreen, AfterBlue,
                  for (int i = 0; i < 100; i++) {
                      [NSGraphicsContext saveGraphicsState];
                      [after_colour((unsigned)i << 16) set];
                  }
                  for (int i = 0; i < 100; i++) [NSGraphicsContext restoreGraphicsState]);
}

static void test_a_pattern_is_the_colour_of_both(void) {
    /* (the picture is only magenta: where the pattern lies is a matter of other tests) */
    NSColor *pattern = [NSColor colorWithPatternImage:[NSImage imageWithSize:NSMakeSize(4, 4) flipped:NO
                                                              drawingHandler:^BOOL(NSRect r) {
        [after_colour(AfterMagenta) set];
        NSRectFill(r);
        return YES;
    }]];
    ASSERT_LEAVES("both", AfterMagenta, AfterMagenta, [pattern set]);
    ASSERT_LEAVES("fill", AfterMagenta, AfterBlue, [pattern setFill]);
    ASSERT_LEAVES("stroke", AfterGreen, AfterMagenta, [pattern setStroke]);
    ASSERT_LEAVES("then a colour of CoreGraphics", AfterRed, AfterMagenta,
                  [pattern set];
                  CGContextSetRGBFillColor(current_cg(), 1, 0, 0, 1));
    ASSERT_LEAVES("restored away", AfterGreen, AfterBlue,
                  CGContextSaveGState(current_cg());
                  [pattern set];
                  CGContextRestoreGState(current_cg()));
    ASSERT_LEAVES("restored", AfterMagenta, AfterMagenta,
                  [pattern set];
                  CGContextSaveGState(current_cg());
                  CGContextSetRGBFillColor(current_cg(), 1, 0, 0, 1);
                  CGContextSetRGBStrokeColor(current_cg(), 1, 0, 0, 1);
                  CGContextRestoreGState(current_cg()));
    ASSERT_LEAVES("half of the alpha", 0xff80ff, 0xff80ff, [pattern set]; CGContextSetAlpha(current_cg(), 0.5));
    ASSERT_LEAVES("text", AfterMagenta, AfterMagenta,
                  [@"Text" drawInRect:kAfterRect withAttributes:@{ NSForegroundColorAttributeName : pattern }]);

    /* the fill does not use up the path of the stroke */
    Canvas c = canvas_make();
    _CRGraphicsContextPush(c.context, CanvasH, YES);
    [pattern setFill];
    [after_colour(AfterRed) setStroke];
    CGContextSetLineWidth(c.context, 6);
    CGContextAddRect(c.context, CGRectMake(20, 20, 40, 40));
    CGContextDrawPath(c.context, kCGPathFillStroke);
    [pattern setStroke];
    CGContextAddRect(c.context, CGRectMake(120, 20, 40, 40));
    CGContextDrawPath(c.context, kCGPathStroke);
    _CRGraphicsContextPop();
    unsigned inside = canvas_pixel(c, 40, 40), edge = canvas_pixel(c, 40, 20);
    unsigned other = canvas_pixel(c, 140, 40), otherEdge = canvas_pixel(c, 140, 20);
    canvas_free(c);
    ASSERT_EQ(inside, AfterMagenta);
    ASSERT_EQ(edge, AfterRed);
    ASSERT_EQ(other, 0xffffff);
    ASSERT_EQ(otherEdge, AfterMagenta);
}

/* What the library draws with colours of its own does not change those of the program */
static void test_pictures_and_shapes_leave_the_colours(void) {
    NSRect rect = NSMakeRect(4, 4, 60, 60);
    NSImage *image = [NSImage imageWithSize:NSMakeSize(8, 8) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [after_colour(AfterRed) set];
        NSRectFill(r);
        return YES;
    }];
    ASSERT_LEAVES("a picture", AfterGreen, AfterBlue, [image drawInRect:rect]);
    NSImage *symbol = [NSImage imageNamed:NSImageNameAddTemplate];
    ASSERT_LEAVES("a template picture", AfterGreen, AfterBlue, [symbol drawInRect:rect]);
    NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:after_colour(AfterRed) endingColor:after_colour(AfterMagenta)];
    ASSERT_LEAVES("a gradient", AfterGreen, AfterBlue, [gradient drawInRect:rect angle:30]);
    ASSERT_LEAVES("a gradient of one circle", AfterGreen, AfterBlue,
                  [gradient drawFromCenter:NSMakePoint(30, 30) radius:10 toCenter:NSMakePoint(30, 30) radius:10
                                   options:NSGradientDrawsBeforeStartingLocation]);
    ASSERT_LEAVES("paths", AfterGreen, AfterBlue,
                  NSBezierPath *path = [NSBezierPath bezierPathWithOvalInRect:rect];
                  [path fill];
                  [path stroke]);
    CALayer *layer = [CALayer layer];
    layer.backgroundColor = (__bridge CGColorRef)after_colour(AfterMagenta);
    layer.borderColor = (__bridge CGColorRef)[NSColor redColor];
    layer.borderWidth = 3;
    layer.cornerRadius = 5;
    NSView *noView = nil;
    ASSERT_LEAVES("a layer", AfterGreen, AfterBlue, _CRViewPaintLayerTree(noView, layer, current_cg(), 100, 60));
}

/* A colour, which may be see-through, as it is on the white canvas */
static unsigned on_white(NSColor *color) {
    double alpha = color.alphaComponent;
    double parts[3] = { color.redComponent, color.greenComponent, color.blueComponent };
    unsigned seen = 0;
    for (int k = 0; k < 3; k++) seen = seen << 8 | (unsigned)lround((parts[k] * alpha + 1 - alpha) * 255);
    return seen;
}

/* What a subclass of a box finds which draws after [super drawRect:]. (A box whose class does not draw itself draws nothing
   there on macOS, so this was measured with a subclass.) */
static void test_a_box_leaves_the_colours_which_appkit_leaves(void) {
    render_prepare_colours();
    NSColor *red = after_colour(AfterRed), *magenta = after_colour(AfterMagenta), *clear = [NSColor clearColor];
    unsigned title = on_white([NSColor labelColor]);
    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(0, 0, 100, 60)];
    NSBoxType panels[] = { NSBoxPrimary, NSBoxSecondary };
    for (int i = 0; i < 2; i++) {
        box.boxType = panels[i];
        box.title = @"Title";
        box.titlePosition = NSAtTop;
        ASSERT_LEAVES("a panel with a title", title, title, [box drawRect:box.bounds]);
        box.title = @"";
        ASSERT_LEAVES("a panel with an empty title", AfterGreen, AfterBlue, [box drawRect:box.bounds]);
        box.title = @"Title";
        box.titlePosition = NSNoTitle;
        ASSERT_LEAVES("a panel without a title", AfterGreen, AfterBlue, [box drawRect:box.bounds]);
    }
    box.boxType = NSBoxOldStyle;
    box.borderColor = magenta; /* (AppKit has the last colour of its groove here, white) */
    ASSERT_LEAVES("old style without a title", AfterMagenta, AfterMagenta, [box drawRect:box.bounds]);
    box.titlePosition = NSAtTop;
    ASSERT_LEAVES("old style with a title", title, title, [box drawRect:box.bounds]);

    box.boxType = NSBoxCustom; /* it never shows its title */
    box.borderWidth = 2;
    box.fillColor = red;
    for (int radius = 0; radius < 10; radius += 5) {
        box.cornerRadius = radius;
        ASSERT_LEAVES("custom", AfterMagenta, AfterMagenta, [box drawRect:box.bounds]);
    }
    box.fillColor = clear;
    ASSERT_LEAVES("custom, clear fill", AfterMagenta, AfterMagenta, [box drawRect:box.bounds]);
    box.borderWidth = 0;
    ASSERT_LEAVES("custom, clear fill, no border", 0xffffff, 0xffffff, [box drawRect:box.bounds]);
    box.fillColor = red;
    ASSERT_LEAVES("custom, no border", AfterRed, AfterRed, [box drawRect:box.bounds]);
    box.borderWidth = 2;
    box.borderColor = clear;
    ASSERT_LEAVES("custom, clear border", 0xffffff, 0xffffff, [box drawRect:box.bounds]);
}

/* A drawing starts with black, not with a colour which was used before, and brings back the colours from before it */
static void test_drawing_starts_with_black(void) {
    Canvas c = canvas_make();
    CGContextSetRGBFillColor(c.context, 1, 0, 0, 1);
    CGContextSetRGBStrokeColor(c.context, 1, 0, 1, 1);
    CGContextSetLineWidth(c.context, 10);
    _CRGraphicsContextPush(c.context, CanvasH, YES);
    CGContextFillRect(c.context, CGRectMake(0, 0, 20, 20));
    CGContextStrokeRect(c.context, CGRectMake(35, 5, 20, 20));
    [NSBezierPath fillRect:NSMakeRect(70, 0, 20, 20)];
    [NSBezierPath strokeRect:NSMakeRect(105.5, 5, 20, 20)]; /* (one wide, whatever the line width of the context) */
    [after_colour(AfterGreen) set];
    _CRGraphicsContextPop();
    CGContextFillRect(c.context, CGRectMake(0, 40, 20, 20));
    CGContextStrokeRect(c.context, CGRectMake(35, 45, 20, 20));
    unsigned seen[] = { canvas_pixel(c, 10, 10), canvas_pixel(c, 35, 15), canvas_pixel(c, 80, 10), canvas_pixel(c, 105, 15),
                        canvas_pixel(c, 10, 50), canvas_pixel(c, 35, 55) };
    canvas_free(c);
    const unsigned expected[] = { AfterBlack, AfterBlack, AfterBlack, AfterBlack, AfterRed, AfterMagenta };
    for (int i = 0; i < 6; i++) ASSERT_EQ(seen[i], expected[i]);

    /* a colour which was never set is black too, also after the other one was set and used */
    c = canvas_make();
    CGContextSetRGBFillColor(c.context, 1, 0, 0, 1);
    CGContextFillRect(c.context, CGRectMake(0, 0, 20, 20));
    CGContextSetLineWidth(c.context, 10);
    CGContextStrokeRect(c.context, CGRectMake(35, 5, 20, 20));
    unsigned stroked = canvas_pixel(c, 35, 15);
    canvas_free(c);
    ASSERT_EQ(stroked, AfterBlack);
}

/* --- The text of layers: what goes where is that of Core Animation --- */

static _CRTextLayout *layer_layout(NSAttributedString *s, NSSize size, BOOL wrapped, NSUInteger cut, NSTextAlignment align) {
    return [[_CRTextLayout alloc] initWithAttributedString:s size:size wrapped:wrapped cutMode:cut alignment:align];
}

/* Wrapped text has as many lines as go into the height as a whole; the last one has the rest, cut by the mode */
static void test_layer_text_wraps_and_cuts_the_last_line(void) {
    NSAttributedString *s = string_of(kLong);
    CGFloat line = layout_of(s, 0, NSLineBreakByWordWrapping, 0).size.height;
    _CRTextLayout *all = layer_layout(s, NSMakeSize(120, 1000), YES, NSLineBreakByClipping, NSTextAlignmentLeft);
    ASSERT_TRUE(all.lines.count > 3);
    const NSUInteger cuts[] = { NSLineBreakByClipping, NSLineBreakByTruncatingHead, NSLineBreakByTruncatingMiddle,
                                NSLineBreakByTruncatingTail };
    for (int i = 0; i < 4; i++) {
        ASSERT_EQ(layer_layout(s, NSMakeSize(120, line * 0.6), YES, cuts[i], NSTextAlignmentLeft).lines.count, 1);
        ASSERT_EQ(layer_layout(s, NSMakeSize(120, line * 2 - 1), YES, cuts[i], NSTextAlignmentLeft).lines.count, 1);
        _CRTextLayout *two = layer_layout(s, NSMakeSize(120, line * 2.5), YES, cuts[i], NSTextAlignmentLeft);
        ASSERT_EQ(two.lines.count, 2);
        ASSERT_NSEQ(line_text(two.lines[0]), line_text(all.lines[0]));
        ASSERT_EQ(NSMaxRange(two.lines[1].range), kLong.length);
        ASSERT_EQ(two.lines[1].truncated, i > 0);
        if (i == 0) ASSERT_TRUE(two.lines[1].width > 120);
        else ASSERT_TRUE(two.lines[1].width <= 120 + kEps);
        if (i == 1) ASSERT_TRUE([line_text(two.lines[1]) hasPrefix:@"\u2026"]);
        if (i == 1 || i == 2) ASSERT_TRUE([line_text(two.lines[1]) hasSuffix:@"y"]);
        if (i == 3) ASSERT_TRUE([line_text(two.lines[1]) hasSuffix:@"\u2026"]);
    }
}

/* Every paragraph has its line; what follows a cut paragraph is shown as far as the height goes */
static void test_layer_text_paragraphs(void) {
    NSAttributedString *s = string_of(@"One\nTwo is longer than that and longer\nThree\nFour");
    CGFloat line = layout_of(string_of(@"One"), 0, NSLineBreakByWordWrapping, 0).size.height;
    for (int wrapped = 0; wrapped < 2; wrapped++) {
        _CRTextLayout *l = layer_layout(s, NSMakeSize(120, line * 2.5), wrapped, NSLineBreakByTruncatingTail,
                                        NSTextAlignmentLeft);
        ASSERT_EQ(l.lines.count, 3);
        ASSERT_NSEQ(line_text(l.lines[0]), @"One");
        ASSERT_TRUE(l.lines[1].truncated);
        ASSERT_NSEQ(line_text(l.lines[2]), @"Three");
    }
}

/* A clipped line lies over both edges of the layer when it is centred, over the left one when it is right aligned */
static void test_layer_text_alignment_of_clipped_lines(void) {
    NSAttributedString *s = with_paragraph(kLong, ^(NSMutableParagraphStyle *style) {
        style.alignment = NSTextAlignmentRight;
        style.firstLineHeadIndent = 20;
        style.lineBreakMode = NSLineBreakByTruncatingMiddle;
    });
    const NSTextAlignment aligns[] = { NSTextAlignmentLeft, NSTextAlignmentCenter, NSTextAlignmentRight,
                                       NSTextAlignmentJustified };
    const CGFloat part[] = { 0, 0.5, 1, 0 };
    for (int i = 0; i < 4; i++) {
        _CRTextLayout *l = layer_layout(s, NSMakeSize(120, 20), NO, NSLineBreakByClipping, aligns[i]);
        ASSERT_EQ(l.lines.count, 1);
        ASSERT_NSEQ(line_text(l.lines[0]), kLong);
        ASSERT_DOUBLE_EQ(l.lines[0].x, (120 - l.lines[0].width) * part[i], kEps);
    }
}

static void test_layer_text_justified(void) {
    NSMutableAttributedString *s = string_of(@"The quick brown fox jumps over\nthe lazy dog and  runs away from home");
    [s addAttribute:NSForegroundColorAttributeName value:[NSColor redColor] range:NSMakeRange(6, 8)];
    _CRTextLayout *left = layer_layout(s, NSMakeSize(130, 1000), YES, NSLineBreakByClipping, NSTextAlignmentLeft);
    _CRTextLayout *l = layer_layout(s, NSMakeSize(130, 1000), YES, NSLineBreakByClipping, NSTextAlignmentJustified);
    ASSERT_EQ(l.lines.count, left.lines.count);
    ASSERT_TRUE(l.lines.count >= 4);
    int justified = 0;
    for (NSUInteger i = 0; i < l.lines.count; i++) {
        _CRTextLayoutLine *line = l.lines[i];
        ASSERT_NSEQ(line_text(line), line_text(left.lines[i]));
        ASSERT_DOUBLE_EQ(line.x, 0, kEps);
        NSUInteger end = NSMaxRange(line.range);
        BOOL last = end == s.length || [s.string characterAtIndex:end] == '\n';
        if (last || [line_text(line) rangeOfString:@" "].location == NSNotFound) {
            ASSERT_DOUBLE_EQ(line.width, left.lines[i].width, kEps);
            continue;
        }
        ASSERT_DOUBLE_EQ(line.width, 130, kEps);
        CGFloat x = 0;
        for (_CRTextLayoutRun *run in line.runs) {
            ASSERT_DOUBLE_EQ(run.x, x, kEps);
            x += run.width;
        }
        justified++;
    }
    ASSERT_TRUE(justified >= 2);
}

static void test_textlayout_sizes(void) {
    NSAttributedString *both = red_and_blue();
    NSSize size = [both size];
    NSSize first = [[both attributedSubstringFromRange:NSMakeRange(0, 7)] size];
    NSSize second = [[both attributedSubstringFromRange:NSMakeRange(7, 8)] size];
    ASSERT_TRUE(size.width > 40);
    ASSERT_TRUE(fabs(size.width - (first.width + second.width)) <= 3.0);
    ASSERT_TRUE(fabs(size.height - first.height) <= 1.0);

    /* bounding rect: one line without UsesLineFragmentOrigin, wrapped with it */
    NSAttributedString *text = string_of(kLong);
    NSRect line = [text boundingRectWithSize:NSMakeSize(100, 1000) options:0];
    NSRect wrapped = [text boundingRectWithSize:NSMakeSize(100, 1000) options:NSStringDrawingUsesLineFragmentOrigin];
    ASSERT_TRUE(line.size.width > 150);
    ASSERT_TRUE(wrapped.size.width <= 100 + kEps);
    ASSERT_TRUE(wrapped.size.height > line.size.height * 2);
    ASSERT_DOUBLE_EQ(line.origin.x, 0, kEps);
    NSRect fromString = [kLong boundingRectWithSize:NSMakeSize(100, 1000)
                                            options:NSStringDrawingUsesLineFragmentOrigin
                                         attributes:plain_attributes(14)];
    ASSERT_DOUBLE_EQ(fromString.size.height, wrapped.size.height, kEps);
    ASSERT_DOUBLE_EQ(fromString.size.width, wrapped.size.width, kEps);
    /* narrower is taller */
    NSRect narrow = [text boundingRectWithSize:NSMakeSize(60, 1000) options:NSStringDrawingUsesLineFragmentOrigin];
    ASSERT_TRUE(narrow.size.height >= wrapped.size.height);
    /* an unlimited width is one line */
    NSRect unlimited = [text boundingRectWithSize:NSMakeSize(0, 0) options:NSStringDrawingUsesLineFragmentOrigin];
    ASSERT_DOUBLE_EQ(unlimited.size.width, line.size.width, kEps);
}

/* A picture: cells of a list of songs with tinted titles (runs of several colours in one cell), truncated, right and
   centre aligned, selected */
@interface TLPictureView : NSView
@end

@implementation TLPictureView
- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor whiteColor] setFill];
    [NSBezierPath fillRect:self.bounds];
    NSFont *font = [NSFont systemFontOfSize:13];
    NSColor *text = [NSColor blackColor];
    NSColor *red = [NSColor colorWithRed:0.78 green:0.12 blue:0.12 alpha:1];
    NSColor *blue = [NSColor colorWithRed:0.12 green:0.24 blue:0.86 alpha:1];
    NSColor *green = [NSColor colorWithRed:0.08 green:0.59 blue:0.24 alpha:1];
    NSColor *grey = [NSColor colorWithRed:0.55 green:0.55 blue:0.55 alpha:1];
    struct { NSTextAlignment alignment; BOOL selected; NSArray *parts; } rows[] = {
        { NSTextAlignmentLeft, NO, @[ @[ @"Unknown Artist", red ], @[ @" - Album Name", blue ] ] },
        { NSTextAlignmentLeft, NO, @[ @[ @"Title of the track", text ], @[ @" // Track Artist", green ], @[ @" and a long tail of text which gets truncated", grey ] ] },
        { NSTextAlignmentRight, NO, @[ @[ @"Right ", red ], @[ @"aligned ", text ], @[ @"runs", blue ] ] },
        { NSTextAlignmentCenter, NO, @[ @[ @"Centre ", green ], @[ @"aligned ", text ], @[ @"runs", red ] ] },
        { NSTextAlignmentLeft, YES, @[ @[ @"Selected row ", [NSColor whiteColor] ], @[ @"with a dimmed tail", [NSColor colorWithRed:0.8 green:0.85 blue:1 alpha:1] ] ] },
    };
    for (int i = 0; i < 5; i++) {
        NSRect row = NSMakeRect(0, i * 22, 250, 22);
        if (rows[i].selected) {
            [[NSColor colorWithRed:0.2 green:0.45 blue:0.85 alpha:1] setFill];
        } else {
            [(i % 2 ? [NSColor colorWithRed:0.95 green:0.95 blue:0.95 alpha:1] : [NSColor whiteColor]) setFill];
        }
        [NSBezierPath fillRect:row];
        NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
        style.alignment = rows[i].alignment;
        style.lineBreakMode = NSLineBreakByTruncatingTail;
        NSMutableAttributedString *s = [[NSMutableAttributedString alloc] init];
        for (NSArray *part in rows[i].parts) {
            [s appendAttributedString:[[NSAttributedString alloc] initWithString:part[0]
                                                                      attributes:@{ NSFontAttributeName : font,
                                                                                    NSForegroundColorAttributeName : part[1],
                                                                                    NSParagraphStyleAttributeName : style }]];
        }
        [s drawInRect:NSInsetRect(row, 6, 0)];
    }
}
@end

static void test_picture_of_tinted_cells(void) {
    const char *folder = getenv("CR_TEST_SHOTS");
    if (!folder) SKIP_TEST("CR_TEST_SHOTS is not set");
    TLPictureView *view = [[TLPictureView alloc] initWithFrame:NSMakeRect(0, 0, 250, 110)];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:view.frame
                                                   styleMask:NSWindowStyleMaskTitled
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    [window.contentView addSubview:view];
    [window makeKeyAndOrderFront:nil];
    pump();
    [view setNeedsDisplay:YES];
    pump();
    CRRender r = render_view(window.contentView);
    [window close];
    ASSERT_TRUE(r.width >= 250 && r.height >= 110);
    enum { Zoom = 3 };
    int w = r.width * Zoom, h = r.height * Zoom;
    uint32_t *out = malloc((size_t)w * (size_t)h * 4);
    for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) out[(size_t)y * (size_t)w + (size_t)x] = render_pixel(r, x / Zoom, y / Zoom) | 0xff000000;
    }
    render_free(r);
#ifdef _WIN32
    NSString *path = [NSString stringWithFormat:@"%s/textlayout-tinted-cells-windows.png", folder];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef big = CGBitmapContextCreate(out, (size_t)w, (size_t)h, 8, (size_t)w * 4, space,
                                             kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGColorSpaceRelease(space);
    CGImageRef image = CGBitmapContextCreateImage(big);
    NSData *data = png_data(image);
    FILE *file = fopen(path.UTF8String, "wb");
    if (file) {
        fwrite(data.bytes, 1, data.length, file);
        fclose(file);
    }
    CGImageRelease(image);
    CGContextRelease(big);
#else
    NSString *path = [NSString stringWithFormat:@"%s/textlayout-tinted-cells-gtk%d.png", folder, CR_GTK];
    cairo_surface_t *s = cairo_image_surface_create_for_data((unsigned char *)out, CAIRO_FORMAT_RGB24, w, h, w * 4);
    cairo_surface_write_to_png(s, path.UTF8String);
    cairo_surface_destroy(s);
#endif
    free(out);
}

void run_textlayout_tests(void) {
    printf("\n=== textlayout ===\n");
    RUN_TEST(test_textlayout_empty_string);
    RUN_TEST(test_textlayout_only_newlines);
    RUN_TEST(test_textlayout_unbounded_is_one_line);
    RUN_TEST(test_textlayout_wrapped_lines_fit);
    RUN_TEST(test_textlayout_line_count_grows_as_width_shrinks);
    RUN_TEST(test_textlayout_long_word_is_broken_between_characters);
    RUN_TEST(test_textlayout_character_wrapping_breaks_inside_words);
    RUN_TEST(test_textlayout_hyphen_is_a_break_point);
    RUN_TEST(test_textlayout_runs_are_in_order);
    RUN_TEST(test_textlayout_runs_of_a_line_add_up);
    RUN_TEST(test_textlayout_a_wrap_may_fall_inside_a_run_of_two_fonts);
    RUN_TEST(test_textlayout_truncating_tail);
    RUN_TEST(test_textlayout_truncating_head_and_middle);
    RUN_TEST(test_textlayout_ellipsis_has_the_font_of_the_last_visible_run);
    RUN_TEST(test_textlayout_clipping_does_not_shorten);
    RUN_TEST(test_textlayout_truncation_per_paragraph);
    RUN_TEST(test_textlayout_max_lines);
    RUN_TEST(test_textlayout_emoji_is_not_split);
    RUN_TEST(test_textlayout_emoji_sequences_are_not_split);
    RUN_TEST(test_textlayout_alignment);
    RUN_TEST(test_textlayout_justified_paragraph_style);
    RUN_TEST(test_textlayout_justified_string_measures_the_width);
    RUN_TEST(test_textlayout_spacing);
    RUN_TEST(test_textlayout_indents);
    RUN_TEST(test_textlayout_line_height);
    RUN_TEST(test_textlayout_paragraph_style_line_break_mode);
    RUN_TEST(test_textlayout_mixed_sizes_share_a_line);
    RUN_TEST(test_textlayout_kern_widens);
    RUN_TEST(test_textlayout_baselines_of_mixed_runs_agree);
    RUN_TEST(test_textlayout_baseline_offset_moves_a_run);
    RUN_TEST(test_textlayout_underline_and_background_are_drawn);
    RUN_TEST(test_textlayout_clipping_clips_the_drawing);
    RUN_TEST(test_textlayout_draw_two_colours_in_order);
    RUN_TEST(test_textlayout_draw_two_colours_after_a_plain_run);
    RUN_TEST(test_textlayout_draw_truncates_in_the_rect);
    RUN_TEST(test_textlayout_draw_wraps_with_a_wrapping_paragraph_style);
    RUN_TEST(test_textlayout_draw_right_aligned_runs);
    RUN_TEST(test_textlayout_nsstring_draws_an_underline);
    RUN_TEST(test_textlayout_one_run_is_drawn_as_before);
    RUN_TEST(test_nsstring_in_a_rect_wraps_by_default);
    RUN_TEST(test_a_line_starts_at_the_top_of_a_higher_rect);
    RUN_TEST(test_a_line_is_centred_in_a_row);
    RUN_TEST(test_text_leaves_its_colour_in_the_context);
    RUN_TEST(test_text_which_draws_nothing_leaves_the_colours);
    RUN_TEST(test_text_of_several_runs_leaves_the_colour_of_the_last);
    RUN_TEST(test_cut_text_leaves_the_colour_of_what_shows);
    RUN_TEST(test_decorated_text_leaves_the_colour_of_the_text);
    RUN_TEST(test_text_leaves_a_semantic_colour);
    RUN_TEST(test_the_colour_of_a_text_ends_with_the_saved_state);
    RUN_TEST(test_either_api_sets_the_colours_of_both);
    RUN_TEST(test_either_api_restores_the_colours_of_both);
    RUN_TEST(test_the_colours_of_deeply_nested_states);
    RUN_TEST(test_a_pattern_is_the_colour_of_both);
    RUN_TEST(test_pictures_and_shapes_leave_the_colours);
    RUN_TEST(test_drawing_starts_with_black);
    RUN_TEST(test_a_box_leaves_the_colours_which_appkit_leaves);
    RUN_TEST(test_layer_text_wraps_and_cuts_the_last_line);
    RUN_TEST(test_layer_text_paragraphs);
    RUN_TEST(test_layer_text_alignment_of_clipped_lines);
    RUN_TEST(test_layer_text_justified);
    RUN_TEST(test_textlayout_sizes);
    RUN_TEST(test_picture_of_tinted_cells);
}
