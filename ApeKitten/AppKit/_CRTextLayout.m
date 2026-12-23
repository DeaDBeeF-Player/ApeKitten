/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The layout of attributed strings into lines of runs, over the primitives of backend/_crb_text.h (see the header) */
#import "_CRTextLayout.h"
#import <AppKit/NSAppKitCompat.h>
#import <AppKit/NSColor.h>
#import <AppKit/NSFont.h>
#import "_CRDrawing.h"
#import "backend/_crb_text.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

const NSUInteger _CRTextLayoutParagraphLineBreakMode = NSUIntegerMax;

static const CGFloat kFitEpsilon = 0.001;

/* --- The attributes of one run of the attributed string, resolved --- */

@interface _CRTLStyle : NSObject {
@public
    NSRange range;
    NSString *family;
    CGFloat size;
    CRFontTraits traits;
    CGFloat oblique; /* NSObliquenessAttributeName: the slant of the text, 0.2 is the usual italic one */
    CGFloat rgba[4];
    BOOL hasBackground;
    CGFloat background[4];
    BOOL underline;
    BOOL strike;
    CGFloat baselineOffset;
    CGFloat kern;
    CGFloat ascent, descent, leading;
    CGFloat ellipsisWidth;
    BOOL ellipsisKnown;
    NSParagraphStyle *paragraph;
}
@end

@implementation _CRTLStyle
@end

/* --- The measured pieces --- */

@interface _CRTextLayoutRun ()
@property (readwrite) NSRange range;
@property (readwrite) BOOL isEllipsis;
@property (readwrite, copy) NSString *text;
@property (readwrite) CGFloat x;
@property (readwrite) CGFloat width;
@property (readwrite, strong) _CRTLStyle *style;
@end

@implementation _CRTextLayoutRun
- (NSString *)fontFamily {
    return self.style->family;
}
- (CGFloat)fontSize {
    return self.style->size;
}
- (BOOL)bold {
    return (self.style->traits & CRFontTraitBold) != 0;
}
- (BOOL)italic {
    return (self.style->traits & CRFontTraitItalic) != 0 || self.style->oblique != 0.0;
}
- (NSUInteger)fontTraits {
    return self.style->traits;
}
@end

@interface _CRTextLayoutLine ()
@property (readwrite) NSRange range;
@property (readwrite) BOOL truncated;
@property (readwrite, copy) NSArray<_CRTextLayoutRun *> *runs;
@property (readwrite) CGFloat x;
@property (readwrite) CGFloat width;
@property (readwrite) CGFloat top;
@property (readwrite) CGFloat height;
@property (readwrite) CGFloat baseline;
@end

@implementation _CRTextLayoutLine {
@public
    CGFloat _ascent, _descent, _leading;
    NSParagraphStyle *_paragraph;
    CGFloat _leftEdge, _rightEdge; /* the box of the line; _rightEdge is INFINITY when there is no width */
    CGFloat _alignment;            /* 0 left, 0.5 centre, 1 right */
    BOOL _justified;               /* (the last line of a paragraph stays as it is) */
    BOOL _lastOfParagraph;
}
@end

/* --- Characters --- */

static BOOL is_terminator(unichar c) {
    return c == '\n' || c == '\r' || c == 0x2028 || c == 0x2029 || c == 0x0085;
}

static BOOL is_space(unichar c) {
    return c == ' ' || c == '\t';
}

static BOOL is_alnum(unichar c) {
    return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c >= 0x00C0;
}

static BOOL is_ideograph(unichar c) {
    return (c >= 0x2E80 && c <= 0xA4CF && c != 0x3000) || (c >= 0xAC00 && c <= 0xD7A3) || (c >= 0xFF00 && c <= 0xFFEF) ||
           (c >= 0xF900 && c <= 0xFAFF);
}

static BOOL is_extend(uint32_t cp) {
    return (cp >= 0x0300 && cp <= 0x036F) || (cp >= 0x0483 && cp <= 0x0489) || (cp >= 0x0591 && cp <= 0x05BD) ||
           (cp >= 0x064B && cp <= 0x065F) || cp == 0x0670 || (cp >= 0x1AB0 && cp <= 0x1AFF) ||
           (cp >= 0x1DC0 && cp <= 0x1DFF) || (cp >= 0x20D0 && cp <= 0x20FF) || cp == 0x3099 || cp == 0x309A ||
           (cp >= 0xFE00 && cp <= 0xFE0F) || (cp >= 0xFE20 && cp <= 0xFE2F) || (cp >= 0x1F3FB && cp <= 0x1F3FF) ||
           (cp >= 0xE0020 && cp <= 0xE007F) || (cp >= 0xE0100 && cp <= 0xE01EF);
}

static BOOL is_regional_indicator(uint32_t cp) {
    return cp >= 0x1F1E6 && cp <= 0x1F1FF;
}

/* The code point at i and the number of UTF-16 units it takes */
static uint32_t code_point_at(const unichar *chars, NSUInteger length, NSUInteger i, NSUInteger *units) {
    unichar c = chars[i];
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < length && chars[i + 1] >= 0xDC00 && chars[i + 1] <= 0xDFFF) {
        *units = 2;
        return 0x10000u + (((uint32_t)c - 0xD800u) << 10) + ((uint32_t)chars[i + 1] - 0xDC00u);
    }
    *units = 1;
    return c;
}

/* The first index after the character at i which is not inside it */
static NSUInteger next_boundary(const unichar *chars, NSUInteger length, NSUInteger i) {
    NSUInteger units = 1;
    uint32_t cp = code_point_at(chars, length, i, &units);
    NSUInteger j = i + units;
    if (is_regional_indicator(cp) && j < length) {
        NSUInteger u2 = 1;
        if (is_regional_indicator(code_point_at(chars, length, j, &u2))) j += u2;
    }
    BOOL joined = NO;
    while (j < length) {
        NSUInteger u2 = 1;
        uint32_t cp2 = code_point_at(chars, length, j, &u2);
        if (is_terminator((unichar)cp2)) break;
        if (joined) {
            j += u2;
            joined = cp2 == 0x200D;
        } else if (cp2 == 0x200D) {
            j += u2;
            joined = YES;
        } else if (is_extend(cp2)) {
            j += u2;
        } else {
            break;
        }
    }
    return j;
}

/* --- Search --- */

/* The largest i in [0, count) for which pred is true, if it is true for the first few and false after them (tested
   in steps of growing size from the start, so that the cost depends on the answer, not on count); -1 if none */
static NSInteger largest_true(NSInteger count, BOOL (^pred)(NSInteger)) {
    NSInteger lo = -1, idx = 0, step = 4;
    while (idx < count && pred(idx)) {
        lo = idx;
        idx += step;
        step *= 2;
    }
    NSInteger hi = idx < count ? idx : count;
    while (hi - lo > 1) {
        NSInteger mid = lo + (hi - lo) / 2;
        if (pred(mid)) lo = mid;
        else hi = mid;
    }
    return lo;
}

/* --- The layout --- */

@implementation _CRTextLayout {
    NSAttributedString *_attr;
    unichar *_chars;
    NSUInteger _length;
    BOOL *_bound; /* _bound[i]: a line may break before the unit i (_length + 1 entries) */
    NSMutableArray<_CRTLStyle *> *_styles;
    CGFloat _width;
    NSUInteger _mode;
    NSUInteger _maxLines;
    BOOL _stopped;
    BOOL _clip; /* a paragraph is clipped: the drawing is clipped to the width */
    NSUInteger _lastLineMode; /* how the last line is cut when text follows */
    /* The text of a layer: the alignment instead of that of the paragraph styles, the height for whole lines, and the
       height of the lines so far */
    BOOL _isLayer;
    NSTextAlignment _layerAlignment;
    CGFloat _layerHeight, _usedHeight;
    NSMutableArray<_CRTextLayoutLine *> *_lines;
    NSSize _size;
}

@synthesize lines = _lines;
@synthesize size = _size;

- (void)dealloc {
    free(_chars);
    free(_bound);
}

- (instancetype)initWithAttributedString:(NSAttributedString *)string
                                   width:(CGFloat)width
                           lineBreakMode:(NSUInteger)lineBreakMode
                                maxLines:(NSUInteger)maxLines {
    self = [super init];
    if (!self) return nil;
    _width = width > 0 && width < 1e8 ? width : 0;
    _mode = lineBreakMode;
    _maxLines = maxLines;
    _lastLineMode = NSLineBreakByTruncatingTail;
    [self layOut:string];
    return self;
}

- (instancetype)initWithAttributedString:(NSAttributedString *)string
                                    size:(NSSize)size
                                 wrapped:(BOOL)wrapped
                                 cutMode:(NSUInteger)cutMode
                               alignment:(NSTextAlignment)alignment {
    self = [super init];
    if (!self) return nil;
    _width = size.width > 0 && size.width < 1e8 ? size.width : 0;
    _mode = wrapped ? NSLineBreakByWordWrapping : cutMode;
    _lastLineMode = cutMode;
    _isLayer = YES;
    _layerAlignment = alignment;
    _layerHeight = size.height;
    [self layOut:string];
    return self;
}

- (void)layOut:(NSAttributedString *)string {
    _attr = string ?: [[NSAttributedString alloc] initWithString:@""];
    _lines = [NSMutableArray array];
    _length = _attr.length;
    _chars = malloc((_length + 1) * sizeof(unichar));
    if (_length) [_attr.string getCharacters:_chars range:NSMakeRange(0, _length)];
    _bound = calloc(_length + 1, sizeof(BOOL));
    _bound[0] = YES;
    for (NSUInteger i = 0; i < _length;) {
        NSUInteger j = next_boundary(_chars, _length, i);
        if (j > _length) j = _length;
        _bound[j] = YES;
        i = j;
    }
    [self buildStyles];
    [self layoutParagraphs];
    [self finish];
}

/* --- Styles --- */

- (_CRTLStyle *)styleForAttributes:(NSDictionary *)attrs range:(NSRange)range {
    _CRTLStyle *st = [[_CRTLStyle alloc] init];
    st->range = range;
    NSFont *font = [attrs objectForKey:NSFontAttributeName];
    st->family = (font && font.fontName) ? font.fontName : _CRSystemFontFamily();
    st->size = font ? font.pointSize : 13.0;
    st->traits = _CRFontTraits(font);
    id oblique = [attrs objectForKey:NSObliquenessAttributeName];
    st->oblique = [oblique isKindOfClass:[NSNumber class]] ? [oblique doubleValue] : 0.0;
    NSColor *color = [attrs objectForKey:NSForegroundColorAttributeName] ?: [NSColor labelColor];
    st->rgba[0] = color.redComponent;
    st->rgba[1] = color.greenComponent;
    st->rgba[2] = color.blueComponent;
    st->rgba[3] = color.alphaComponent;
    NSColor *back = [attrs objectForKey:NSBackgroundColorAttributeName];
    if (back) {
        st->hasBackground = YES;
        st->background[0] = back.redComponent;
        st->background[1] = back.greenComponent;
        st->background[2] = back.blueComponent;
        st->background[3] = back.alphaComponent;
    }
    id underline = [attrs objectForKey:NSUnderlineStyleAttributeName];
    st->underline = [underline isKindOfClass:[NSNumber class]] && [underline integerValue] != 0;
    id strike = [attrs objectForKey:NSStrikethroughStyleAttributeName];
    st->strike = [strike isKindOfClass:[NSNumber class]] && [strike integerValue] != 0;
    id offset = [attrs objectForKey:NSBaselineOffsetAttributeName];
    st->baselineOffset = [offset isKindOfClass:[NSNumber class]] ? [offset doubleValue] : 0.0;
    id kern = [attrs objectForKey:NSKernAttributeName];
    st->kern = [kern isKindOfClass:[NSNumber class]] ? [kern doubleValue] : 0.0;
    st->paragraph = _isLayer ? nil : [attrs objectForKey:NSParagraphStyleAttributeName];
    CGFloat a = 0, d = 0, l = 0;
    _crb_font_metrics(st->family, st->size, st->traits, &a, &d, &l);
    st->ascent = ceil(a);
    st->descent = ceil(d);
    st->leading = ceil(l);
    return st;
}

- (void)buildStyles {
    _styles = [NSMutableArray array];
    if (_length == 0) {
        [_styles addObject:[self styleForAttributes:_attr.attributes range:NSMakeRange(0, 0)]];
        return;
    }
    [_attr enumerateAttributesInRange:NSMakeRange(0, _length)
                              options:0
                           usingBlock:^(NSDictionary<NSString *, id> *attrs, NSRange range, BOOL *stop) {
                               (void)stop;
                               [self->_styles addObject:[self styleForAttributes:attrs range:range]];
                           }];
}

/* The index of the style of the unit at i (the last one for an i behind the end) */
- (NSUInteger)styleIndexAt:(NSUInteger)i {
    NSUInteger lo = 0, hi = _styles.count;
    while (hi - lo > 1) {
        NSUInteger mid = lo + (hi - lo) / 2;
        if (_styles[mid]->range.location <= i) lo = mid;
        else hi = mid;
    }
    return lo;
}

/* --- Measuring --- */

static NSString *substring(const unichar *chars, NSUInteger from, NSUInteger to) {
    return [NSString stringWithCharacters:chars + from length:to - from];
}

static CGFloat measure_plain(_CRTLStyle *st, NSString *s) {
    NSString *keep __attribute__((objc_precise_lifetime)) = s;
    const char *utf8 = keep.UTF8String;
    return utf8 ? _crb_text_measure_run(st->family, st->size, st->traits, utf8, strlen(utf8)) : 0;
}

/* The width of the text in the style: with a kern value every character is measured alone (the pair kerning of the
   font does not apply) and gets the kern after it */
static CGFloat measure_string(_CRTLStyle *st, NSString *s) {
    if (st->kern == 0.0) return measure_plain(st, s);
    CGFloat w = 0;
    NSUInteger n = s.length;
    for (NSUInteger i = 0; i < n;) {
        NSRange r = [s rangeOfComposedCharacterSequenceAtIndex:i];
        if (r.length == 0) break;
        w += measure_plain(st, [s substringWithRange:r]) + st->kern;
        i = NSMaxRange(r);
    }
    return w;
}

/* The width of the units [a, b) as runs of their styles */
- (CGFloat)widthFrom:(NSUInteger)a to:(NSUInteger)b {
    if (b <= a) return 0;
    CGFloat w = 0;
    for (NSUInteger k = [self styleIndexAt:a]; k < _styles.count; k++) {
        _CRTLStyle *st = _styles[k];
        if (st->range.location >= b) break;
        NSUInteger sa = MAX(a, st->range.location), sb = MIN(b, NSMaxRange(st->range));
        if (sb > sa) w += measure_string(st, substring(_chars, sa, sb));
    }
    return w;
}

- (CGFloat)ellipsisWidth:(_CRTLStyle *)st {
    if (!st->ellipsisKnown) {
        st->ellipsisWidth = measure_string(st, @"\u2026");
        st->ellipsisKnown = YES;
    }
    return st->ellipsisWidth;
}

/* The end of [a, b) without the spaces at the end */
- (NSUInteger)trimmedEndFrom:(NSUInteger)a to:(NSUInteger)b {
    while (b > a && is_space(_chars[b - 1])) b--;
    return b;
}

/* The break points after a, up to and including b */
- (NSUInteger *)boundariesAfter:(NSUInteger)a upTo:(NSUInteger)b includingEnd:(BOOL)includeEnd count:(NSUInteger *)count {
    NSUInteger n = 0;
    for (NSUInteger p = a + 1; p < b; p++) if (_bound[p]) n++;
    NSUInteger *out = malloc((n + 2) * sizeof(NSUInteger));
    n = 0;
    for (NSUInteger p = a + 1; p < b; p++) if (_bound[p]) out[n++] = p;
    if (includeEnd) out[n++] = b;
    *count = n;
    return out;
}

/* The places where a line may be wrapped in word wrapping, the end included */
- (NSUInteger *)wordBreaksAfter:(NSUInteger)a upTo:(NSUInteger)b count:(NSUInteger *)count {
    NSUInteger *out = malloc((b - a + 1) * sizeof(NSUInteger));
    NSUInteger n = 0;
    for (NSUInteger p = a + 1; p < b; p++) {
        if (!_bound[p]) continue;
        unichar prev = _chars[p - 1], cur = _chars[p];
        BOOL ok = NO;
        if (is_space(prev) && !is_space(cur)) ok = YES;
        else if ((prev == '-' || prev == 0x2010 || prev == 0x2013) && p >= a + 2 && is_alnum(_chars[p - 2]) &&
                 is_alnum(cur)) ok = YES;
        else if (is_ideograph(prev) && is_ideograph(cur)) ok = YES;
        if (ok) out[n++] = p;
    }
    out[n++] = b;
    *count = n;
    return out;
}

/* --- Lines --- */

/* The runs which show [a, b) */
- (void)appendRunsFrom:(NSUInteger)a to:(NSUInteger)b into:(NSMutableArray<_CRTextLayoutRun *> *)runs {
    if (b <= a) return;
    for (NSUInteger k = [self styleIndexAt:a]; k < _styles.count; k++) {
        _CRTLStyle *st = _styles[k];
        if (st->range.location >= b) break;
        NSUInteger sa = MAX(a, st->range.location), sb = MIN(b, NSMaxRange(st->range));
        if (sb <= sa) continue;
        _CRTextLayoutRun *run = [[_CRTextLayoutRun alloc] init];
        run.range = NSMakeRange(sa, sb - sa);
        run.text = substring(_chars, sa, sb);
        run.style = st;
        run.width = measure_string(st, run.text);
        [runs addObject:run];
    }
}

- (void)appendEllipsisWithStyle:(_CRTLStyle *)st into:(NSMutableArray<_CRTextLayoutRun *> *)runs {
    _CRTextLayoutRun *run = [[_CRTextLayoutRun alloc] init];
    run.range = NSMakeRange(NSNotFound, 0);
    run.isEllipsis = YES;
    run.text = @"\u2026";
    run.style = st;
    run.width = [self ellipsisWidth:st];
    [runs addObject:run];
}

- (_CRTextLayoutLine *)lineWithRuns:(NSArray<_CRTextLayoutRun *> *)runs
                              range:(NSRange)range
                          truncated:(BOOL)truncated
                          paragraph:(NSParagraphStyle *)paragraph
                          leftEdge:(CGFloat)leftEdge
                          rightEdge:(CGFloat)rightEdge
                         styleIndex:(NSUInteger)emptyStyle {
    _CRTextLayoutLine *line = [[_CRTextLayoutLine alloc] init];
    line.range = range;
    line.truncated = truncated;
    line.runs = runs;
    CGFloat x = 0, ascent = 0, descent = 0, leading = 0;
    for (_CRTextLayoutRun *run in runs) {
        run.x = x;
        x += run.width;
        _CRTLStyle *st = run.style;
        ascent = MAX(ascent, st->ascent + MAX(st->baselineOffset, 0.0));
        descent = MAX(descent, st->descent + MAX(-st->baselineOffset, 0.0));
        leading = MAX(leading, st->leading);
    }
    if (runs.count == 0) {
        _CRTLStyle *st = _styles[emptyStyle];
        ascent = st->ascent;
        descent = st->descent;
        leading = st->leading;
    }
    line.width = x;
    line->_ascent = ascent;
    line->_descent = descent;
    line->_leading = leading;
    line->_paragraph = paragraph;
    line->_leftEdge = leftEdge;
    line->_rightEdge = rightEdge;
    NSTextAlignment alignment = _isLayer ? _layerAlignment : paragraph ? paragraph.alignment : NSTextAlignmentLeft;
    line->_alignment = alignment == NSTextAlignmentCenter ? 0.5 : alignment == NSTextAlignmentRight ? 1.0 : 0.0;
    line->_justified = alignment == NSTextAlignmentJustified && !isinf(rightEdge);
    return line;
}

/* The line of a paragraph whose text is shown as it is */
- (_CRTextLayoutLine *)plainLineFrom:(NSUInteger)a
                                  to:(NSUInteger)b
                             trimmed:(BOOL)trimmed
                           paragraph:(NSParagraphStyle *)paragraph
                            leftEdge:(CGFloat)leftEdge
                           rightEdge:(CGFloat)rightEdge
                          styleIndex:(NSUInteger)styleIndex {
    NSUInteger shown = trimmed ? [self trimmedEndFrom:a to:b] : b;
    NSMutableArray<_CRTextLayoutRun *> *runs = [NSMutableArray array];
    [self appendRunsFrom:a to:shown into:runs];
    return [self lineWithRuns:runs range:NSMakeRange(a, shown - a) truncated:NO paragraph:paragraph leftEdge:leftEdge
                    rightEdge:rightEdge styleIndex:styleIndex];
}

/* The line of [a, b) which is cut to avail wide with an ellipsis, by the mode (tail, head or middle) */
- (_CRTextLayoutLine *)truncatedLineFrom:(NSUInteger)a
                                      to:(NSUInteger)b
                                   avail:(CGFloat)avail
                                    mode:(NSUInteger)mode
                               paragraph:(NSParagraphStyle *)paragraph
                                leftEdge:(CGFloat)leftEdge
                               rightEdge:(CGFloat)rightEdge {
    NSUInteger count = 0;
    NSUInteger *cuts = [self boundariesAfter:a upTo:b includingEnd:NO count:&count];
    NSMutableArray<_CRTextLayoutRun *> *runs = [NSMutableArray array];
    NSUInteger firstStyle = [self styleIndexAt:a];
    if (mode == NSLineBreakByTruncatingHead) {
        /* the visible text is [cuts[count - 1 - j], b): the larger j, the longer */
        NSInteger j = largest_true((NSInteger)count, ^BOOL(NSInteger k) {
            NSUInteger from = cuts[(NSInteger)count - 1 - k];
            return [self widthFrom:from to:b] + [self ellipsisWidth:self->_styles[[self styleIndexAt:from]]] <=
                   avail + kFitEpsilon;
        });
        NSUInteger from = j >= 0 ? cuts[(NSInteger)count - 1 - j] : b;
        [self appendEllipsisWithStyle:_styles[[self styleIndexAt:MIN(from, b > 0 ? b - 1 : 0)]] into:runs];
        [self appendRunsFrom:from to:b into:runs];
    } else if (mode == NSLineBreakByTruncatingMiddle) {
        CGFloat ellipsis = 0;
        for (NSUInteger k = [self styleIndexAt:a]; k < _styles.count && _styles[k]->range.location < b; k++) {
            ellipsis = MAX(ellipsis, [self ellipsisWidth:_styles[k]]);
        }
        CGFloat budget = MAX(0, avail - ellipsis);
        CGFloat leftBudget = floor(budget / 2.0);
        NSInteger li = largest_true((NSInteger)count, ^BOOL(NSInteger k) {
            return [self widthFrom:a to:cuts[k]] <= leftBudget + kFitEpsilon;
        });
        NSUInteger leftEnd = li >= 0 ? cuts[li] : a;
        CGFloat rightBudget = budget - [self widthFrom:a to:leftEnd];
        NSInteger ri = largest_true((NSInteger)count, ^BOOL(NSInteger k) {
            NSUInteger from = cuts[(NSInteger)count - 1 - k];
            return from >= leftEnd && [self widthFrom:from to:b] <= rightBudget + kFitEpsilon;
        });
        NSUInteger rightStart = ri >= 0 ? cuts[(NSInteger)count - 1 - ri] : b;
        [self appendRunsFrom:a to:leftEnd into:runs];
        [self appendEllipsisWithStyle:_styles[[self styleIndexAt:leftEnd > a ? leftEnd - 1 : a]] into:runs];
        [self appendRunsFrom:rightStart to:b into:runs];
    } else {
        /* tail */
        NSInteger ti = largest_true((NSInteger)count, ^BOOL(NSInteger k) {
            NSUInteger end = [self trimmedEndFrom:a to:cuts[k]];
            _CRTLStyle *st = self->_styles[[self styleIndexAt:end > a ? end - 1 : a]];
            return [self widthFrom:a to:end] + [self ellipsisWidth:st] <= avail + kFitEpsilon;
        });
        NSUInteger end = ti >= 0 ? [self trimmedEndFrom:a to:cuts[ti]] : a;
        [self appendRunsFrom:a to:end into:runs];
        [self appendEllipsisWithStyle:_styles[[self styleIndexAt:end > a ? end - 1 : a]] into:runs];
    }
    free(cuts);
    return [self lineWithRuns:runs range:NSMakeRange(a, b - a) truncated:YES paragraph:paragraph leftEdge:leftEdge
                    rightEdge:rightEdge styleIndex:firstStyle];
}

/* Where the line which starts at `start` ends when the paragraph [paragraphStart, end) is wrapped to avail wide */
- (NSUInteger)wrapEndFrom:(NSUInteger)start
                       to:(NSUInteger)end
                    avail:(CGFloat)avail
                charMode:(BOOL)charMode
                paragraphStart:(NSUInteger)paragraphStart {
    (void)paragraphStart;
    NSUInteger count = 0;
    NSUInteger *cands = charMode ? [self boundariesAfter:start upTo:end includingEnd:YES count:&count]
                                 : [self wordBreaksAfter:start upTo:end count:&count];
    BOOL (^fits)(NSUInteger) = ^BOOL(NSUInteger e) {
        return [self widthFrom:start to:[self trimmedEndFrom:start to:e]] <= avail + kFitEpsilon;
    };
    NSInteger k = largest_true((NSInteger)count, ^BOOL(NSInteger i) { return fits(cands[i]); });
    NSUInteger result;
    if (k >= 0) {
        result = cands[k];
    } else {
        /* the first word is wider than the line: broken between characters */
        free(cands);
        cands = [self boundariesAfter:start upTo:end includingEnd:YES count:&count];
        k = largest_true((NSInteger)count, ^BOOL(NSInteger i) { return fits(cands[i]); });
        result = cands[k >= 0 ? k : 0];
    }
    free(cands);
    return result;
}

- (void)layoutParagraphFrom:(NSUInteger)ps to:(NSUInteger)pe {
    NSUInteger styleIndex = [self styleIndexAt:ps];
    NSParagraphStyle *para = _styles[styleIndex]->paragraph;
    NSUInteger mode = _mode == _CRTextLayoutParagraphLineBreakMode ? (para ? para.lineBreakMode : NSLineBreakByWordWrapping)
                                                                    : _mode;
    BOOL wrap = mode == NSLineBreakByWordWrapping || mode == NSLineBreakByCharWrapping;
    CGFloat tail = para ? para.tailIndent : 0;
    CGFloat rightEdge = INFINITY;
    if (_width > 0) rightEdge = tail > 0 ? MIN(tail, _width) : _width + tail;
    else if (tail > 0) rightEdge = tail;

    NSUInteger start = ps;
    BOOL first = YES;
    do {
        if (_maxLines && _lines.count >= _maxLines) {
            _stopped = YES;
            return;
        }
        CGFloat leftEdge = para ? (first ? para.firstLineHeadIndent : para.headIndent) : 0;
        if (leftEdge < 0) leftEdge = 0;
        CGFloat avail = isinf(rightEdge) ? INFINITY : MAX(0, rightEdge - leftEdge);
        BOOL lastAllowed = _maxLines && _lines.count + 1 == _maxLines;
        if (_isLayer && wrap) {
            _CRTLStyle *st = _styles[[self styleIndexAt:start]];
            lastAllowed = _usedHeight + 2 * (st->ascent + st->descent + st->leading) > _layerHeight;
        }
        BOOL clipLast = wrap && lastAllowed && _lastLineMode == NSLineBreakByClipping;
        _CRTextLayoutLine *line;
        if (mode == NSLineBreakByClipping) _clip = YES;
        /* (wrapping finds out whether the rest fits by itself, without measuring all of it first) */
        BOOL whole = isinf(avail);
        if (!whole && !(wrap && !lastAllowed)) {
            whole = [self widthFrom:start to:[self trimmedEndFrom:start to:pe]] <= avail + kFitEpsilon;
        }
        if (whole || clipLast || (!wrap && mode == NSLineBreakByClipping)) {
            line = [self plainLineFrom:start to:pe trimmed:NO paragraph:para leftEdge:leftEdge rightEdge:rightEdge
                            styleIndex:styleIndex];
            start = pe;
        } else if (!wrap || lastAllowed) {
            line = [self truncatedLineFrom:start to:pe avail:avail
                                      mode:wrap ? _lastLineMode : mode
                                 paragraph:para leftEdge:leftEdge rightEdge:rightEdge];
            start = pe;
        } else {
            NSUInteger end = [self wrapEndFrom:start to:pe avail:avail charMode:mode == NSLineBreakByCharWrapping
                                paragraphStart:ps];
            line = [self plainLineFrom:start to:end trimmed:end < pe paragraph:para leftEdge:leftEdge
                             rightEdge:rightEdge styleIndex:styleIndex];
            start = end;
        }
        line->_lastOfParagraph = start >= pe;
        _usedHeight += line->_ascent + line->_descent + line->_leading;
        [_lines addObject:line];
        first = NO;
    } while (start < pe);
}

- (void)layoutParagraphs {
    NSUInteger i = 0;
    while (YES) {
        NSUInteger pe = i;
        while (pe < _length && !is_terminator(_chars[pe])) pe++;
        NSUInteger next = pe;
        if (pe < _length) next = (_chars[pe] == '\r' && pe + 1 < _length && _chars[pe + 1] == '\n') ? pe + 2 : pe + 1;
        [self layoutParagraphFrom:i to:pe];
        if (_stopped || next >= _length || (_isLayer && _usedHeight >= _layerHeight)) break;
        i = next;
    }
}

/* Whether the spaces between two words end before the unit at i */
- (BOOL)gapEndsAt:(NSUInteger)i {
    return i > 0 && is_space(_chars[i - 1]) && (i >= _length || !is_space(_chars[i]));
}

/* Widens the spaces between the words so that the line is as wide as its box: a run for every word with its spaces */
- (void)justifyLine:(_CRTextLayoutLine *)line {
    NSMutableArray<_CRTextLayoutRun *> *words = [NSMutableArray array];
    NSUInteger gaps = 0;
    for (_CRTextLayoutRun *run in line.runs) {
        NSUInteger from = run.range.location, end = NSMaxRange(run.range);
        for (NSUInteger i = from + 1; i <= end; i++) {
            BOOL gap = [self gapEndsAt:i];
            if (i < end && !gap) continue;
            [self appendRunsFrom:from to:i into:words];
            gaps += gap;
            from = i;
        }
    }
    CGFloat width = 0;
    for (_CRTextLayoutRun *word in words) width += word.width;
    CGFloat slack = line->_rightEdge - line->_leftEdge - width;
    if (gaps == 0 || !(slack > 0)) return;
    CGFloat x = 0;
    for (_CRTextLayoutRun *word in words) {
        word.x = x;
        if ([self gapEndsAt:NSMaxRange(word.range)]) word.width += slack / (CGFloat)gaps;
        x += word.width;
    }
    line.runs = words;
    line.width = x;
}

/* The vertical and horizontal places of the lines, and the size */
- (void)finish {
    for (_CRTextLayoutLine *line in _lines) {
        if (line->_justified && !line->_lastOfParagraph) [self justifyLine:line];
    }
    CGFloat contentRight = 0;
    for (_CRTextLayoutLine *line in _lines) contentRight = MAX(contentRight, line->_leftEdge + line.width);
    CGFloat y = 0, maxRight = 0;
    for (NSUInteger i = 0; i < _lines.count; i++) {
        _CRTextLayoutLine *line = _lines[i];
        NSParagraphStyle *para = line->_paragraph;
        CGFloat natural = line->_ascent + line->_descent + line->_leading;
        CGFloat height = natural;
        if (para) {
            if (para.lineHeightMultiple > 0) height = natural * para.lineHeightMultiple;
            if (para.minimumLineHeight > 0) height = MAX(height, para.minimumLineHeight);
            if (para.maximumLineHeight > 0) height = MIN(height, para.maximumLineHeight);
        }
        line.top = y;
        line.height = height;
        line.baseline = y + line->_ascent + (height - natural);
        CGFloat right = isinf(line->_rightEdge) ? contentRight : line->_rightEdge;
        CGFloat x = line->_leftEdge + (right - line->_leftEdge - line.width) * line->_alignment;
        line.x = _isLayer ? x : MAX(x, line->_leftEdge);
        maxRight = MAX(maxRight, line.x + line.width);
        y += height;
        if (i + 1 < _lines.count) y += line->_lastOfParagraph ? (para ? para.paragraphSpacing : 0) : (para ? para.lineSpacing : 0);
    }
    _size = NSMakeSize(maxRight, y);
}

/* --- Drawing --- */

- (void)drawAtPoint:(NSPoint)origin inContext:(CGContextRef)cg {
    if (!cg) return;
    CGContextSaveGState(cg);
    if (_clip && _width > 0) CGContextClipToRect(cg, CGRectMake(origin.x, origin.y, _width, _size.height));
    for (_CRTextLayoutLine *line in _lines) {
        for (_CRTextLayoutRun *run in line.runs) {
            _CRTLStyle *st = run.style;
            if (!st->hasBackground) continue;
            CGContextSetRGBFillColor(cg, st->background[0], st->background[1], st->background[2], st->background[3]);
            CGContextFillRect(cg, CGRectMake(origin.x + line.x + run.x, origin.y + line.top, run.width, line.height));
        }
    }
    for (_CRTextLayoutLine *line in _lines) {
        for (_CRTextLayoutRun *run in line.runs) {
            _CRTLStyle *st = run.style;
            CGFloat x = origin.x + line.x + run.x;
            CGFloat baseline = origin.y + line.baseline - st->baselineOffset;
            NSString *text __attribute__((objc_precise_lifetime)) = run.text;
            if (st->oblique != 0.0) {
                /* the text sheared about its baseline (to the right for a positive value), the lines not */
                CGContextSaveGState(cg);
                CGAffineTransform shear = { 1, 0, -st->oblique, 1, st->oblique * baseline, 0 };
                CGContextConcatCTM(cg, shear);
            }
            if (st->kern == 0.0) {
                const char *utf8 = text.UTF8String;
                if (utf8) _crb_text_draw_run(cg, x, baseline, st->family, st->size, st->traits, st->rgba, utf8, strlen(utf8));
            } else {
                CGFloat cx = x;
                for (NSUInteger i = 0; i < text.length;) {
                    NSRange r = [text rangeOfComposedCharacterSequenceAtIndex:i];
                    if (r.length == 0) break;
                    NSString *one __attribute__((objc_precise_lifetime)) = [text substringWithRange:r];
                    const char *utf8 = one.UTF8String;
                    if (utf8) {
                        _crb_text_draw_run(cg, cx, baseline, st->family, st->size, st->traits, st->rgba, utf8, strlen(utf8));
                        cx += _crb_text_measure_run(st->family, st->size, st->traits, utf8, strlen(utf8));
                    }
                    cx += st->kern;
                    i = NSMaxRange(r);
                }
            }
            if (st->oblique != 0.0) CGContextRestoreGState(cg);
            if (st->underline || st->strike) {
                CGFloat thickness = MAX(1.0, round(st->size / 14.0));
                CGContextSetRGBFillColor(cg, st->rgba[0], st->rgba[1], st->rgba[2], st->rgba[3]);
                if (st->underline) {
                    CGContextFillRect(cg, CGRectMake(x, baseline + MAX(1.0, round(st->descent * 0.4)), run.width, thickness));
                }
                if (st->strike) {
                    CGContextFillRect(cg, CGRectMake(x, baseline - round(st->ascent * 0.32) - thickness / 2.0, run.width, thickness));
                }
            }
        }
    }
    CGContextRestoreGState(cg);
}

@end
