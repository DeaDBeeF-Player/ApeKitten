/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* The credits of the standard About panel and the reader of the RTF ones */

#import "_CRAboutCredits.h"
#import <AppKit/NSFont.h>
#include <stdlib.h>
#include <string.h>

/* A minimal RTF reader for Credits.rtf. It gives the plain text and the bold and italic runs (both scoped to their
   group, \b0 \i0 \plain end them); it understands \uN with its fallback characters (\ucN, default 1, \uc0 none; a
   fallback is plain text or one \'hh), UTF-16 surrogate pairs in two \u escapes, \'hh (Windows 1252), the special
   characters (\~ \- \_ \emdash \endash \bullet \lquote \rquote \ldblquote \rdblquote \tab \par \line ...), and skips the
   groups \*, \fonttbl, \colortbl, \stylesheet, \info and \pict. Fonts, colours, sizes and alignment are ignored;
   the result has the system font (12 points) with bold and italic through NSFontManager. There are no links. */
typedef struct {
    BOOL bold, italic;
    int uc; /* the number of fallback characters after \uN */
} _CRRTFState;

typedef struct {
    char *text; /* UTF-8, not terminated */
    size_t length, capacity;
    NSUInteger count; /* UTF-16 units in `text` */
    NSMutableArray<NSValue *> *bold, *italic; /* UTF-16 ranges */
    uint32_t high; /* a high surrogate which waits for its low one */
} _CRRTFOut;

static void _cr_rtf_write(_CRRTFOut *o, const void *s, size_t len) {
    if (o->length + len + 1 > o->capacity) { /* one more for the terminator */
        size_t capacity = (o->length + len + 1) * 2;
        char *text = realloc(o->text, capacity);
        if (!text) abort();
        o->text = text;
        o->capacity = capacity;
    }
    memcpy(o->text + o->length, s, len);
    o->length += len;
}

/* The text with the font of every character: the system font, bold and italic where the runs say so. The output gives
   up its text */
static NSAttributedString *_cr_rtf_finish(_CRRTFOut *o) {
    _cr_rtf_write(o, "", 1);
    NSString *text = [NSString stringWithUTF8String:o->text] ?: @"";
    free(o->text);
    o->text = NULL;
    NSMutableAttributedString *result = [[NSMutableAttributedString alloc] initWithString:text];
    if (text.length == 0) return result;
    NSFont *base = [NSFont systemFontOfSize:12];
    NSFontManager *manager = [NSFontManager sharedFontManager];
    [result addAttribute:NSFontAttributeName value:base range:NSMakeRange(0, result.length)];
    NSArray<NSValue *> *runs[2] = { o->bold, o->italic };
    const NSFontTraitMask traits[2] = { NSBoldFontMask, NSItalicFontMask };
    for (int k = 0; k < 2; k++) {
        for (NSValue *v in runs[k]) {
            NSRange range = v.rangeValue;
            if (range.location + range.length > result.length) continue;
            /* convert the font of each piece, which the other trait may have changed already */
            NSFontTraitMask trait = traits[k];
            NSMutableArray<NSValue *> *pieces = [NSMutableArray array];
            NSMutableArray<NSFont *> *fonts = [NSMutableArray array];
            [result enumerateAttribute:NSFontAttributeName
                               inRange:range
                               options:0
                            usingBlock:^(id value, NSRange piece, BOOL *stop) {
                                (void)stop;
                                [pieces addObject:[NSValue valueWithRange:piece]];
                                [fonts addObject:[manager convertFont:value toHaveTrait:trait]];
                            }];
            for (NSUInteger p = 0; p < pieces.count; p++) {
                [result addAttribute:NSFontAttributeName value:fonts[p] range:pieces[p].rangeValue];
            }
        }
    }
    return result;
}

/* The length of the UTF-8 sequence at the start of the n bytes, 0 if it is not one; a NUL is not text */
static size_t _cr_rtf_utf8_length(const uint8_t *s, size_t n) {
    uint8_t c = s[0];
    if (c == 0) return 0;
    if (c < 0x80) return 1;
    size_t len;
    uint32_t code, minimum;
    if ((c & 0xE0) == 0xC0) {
        len = 2;
        code = c & 0x1F;
        minimum = 0x80;
    } else if ((c & 0xF0) == 0xE0) {
        len = 3;
        code = c & 0x0F;
        minimum = 0x800;
    } else if ((c & 0xF8) == 0xF0) {
        len = 4;
        code = c & 0x07;
        minimum = 0x10000;
    } else {
        return 0;
    }
    if (len > n) return 0;
    for (size_t i = 1; i < len; i++) {
        if ((s[i] & 0xC0) != 0x80) return 0;
        code = (code << 6) | (s[i] & 0x3F);
    }
    if (code < minimum || code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF)) return 0;
    return len;
}

/* The number of UTF-16 units of the bytes, or -1 if they are not UTF-8 */
static long _cr_rtf_utf8_count(const uint8_t *s, size_t n) {
    long count = 0;
    for (size_t i = 0; i < n;) {
        size_t len = _cr_rtf_utf8_length(s + i, n - i);
        if (!len) return -1;
        count += len == 4 ? 2 : 1;
        i += len;
    }
    return count;
}

static void _cr_rtf_add_run(NSMutableArray<NSValue *> *runs, NSUInteger pos, NSUInteger n) {
    NSValue *last = runs.lastObject;
    if (last && last.rangeValue.location + last.rangeValue.length == pos) {
        runs[runs.count - 1] = [NSValue valueWithRange:NSMakeRange(last.rangeValue.location, last.rangeValue.length + n)];
    } else {
        [runs addObject:[NSValue valueWithRange:NSMakeRange(pos, n)]];
    }
}

static void _cr_rtf_emit_char(_CRRTFOut *o, const _CRRTFState *st, uint32_t c);

/* Appends valid UTF-8 of n UTF-16 units */
static void _cr_rtf_emit(_CRRTFOut *o, const _CRRTFState *st, const void *s, size_t len, NSUInteger n) {
    if (len == 0) return;
    if (o->high) { /* a high surrogate without its low one */
        o->high = 0;
        _cr_rtf_emit_char(o, st, 0xFFFD);
    }
    if (st->bold) _cr_rtf_add_run(o->bold, o->count, n);
    if (st->italic) _cr_rtf_add_run(o->italic, o->count, n);
    _cr_rtf_write(o, s, len);
    o->count += n;
}

static void _cr_rtf_emit_char(_CRRTFOut *o, const _CRRTFState *st, uint32_t c) {
    if (c == 0 || c > 0x10FFFF || (c >= 0xD800 && c <= 0xDFFF)) c = 0xFFFD;
    uint8_t u8[4];
    size_t n;
    if (c < 0x80) {
        u8[0] = (uint8_t)c;
        n = 1;
    } else if (c < 0x800) {
        u8[0] = (uint8_t)(0xC0 | (c >> 6));
        u8[1] = (uint8_t)(0x80 | (c & 0x3F));
        n = 2;
    } else if (c < 0x10000) {
        u8[0] = (uint8_t)(0xE0 | (c >> 12));
        u8[1] = (uint8_t)(0x80 | ((c >> 6) & 0x3F));
        u8[2] = (uint8_t)(0x80 | (c & 0x3F));
        n = 3;
    } else {
        u8[0] = (uint8_t)(0xF0 | (c >> 18));
        u8[1] = (uint8_t)(0x80 | ((c >> 12) & 0x3F));
        u8[2] = (uint8_t)(0x80 | ((c >> 6) & 0x3F));
        u8[3] = (uint8_t)(0x80 | (c & 0x3F));
        n = 4;
    }
    _cr_rtf_emit(o, st, u8, n, c >= 0x10000 ? 2 : 1);
}

/* \'hh: Windows 1252 (what the RTF files of macOS declare with \ansicpg1252); 0x80..0x9f differ from Latin 1 */
static uint32_t _cr_rtf_cp1252(uint8_t b) {
    static const uint32_t high[32] = {
        0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
        0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178,
    };
    return (b >= 0x80 && b < 0xA0) ? high[b - 0x80] : b;
}

static BOOL _cr_rtf_is_alpha(uint8_t c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'); }

static BOOL _cr_rtf_is_hex(uint8_t c) {
    return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
}

/* The first index after `count` fallback characters of a \uN, from `i`: a fallback is one byte of text or one \'hh;
   line ends are not text; a group edge or any other control word ends the fallback, nothing more is skipped */
static NSUInteger _cr_rtf_skip_fallback(const uint8_t *b, NSUInteger i, NSUInteger len, int count) {
    while (count > 0 && i < len) {
        uint8_t c = b[i];
        if (c == '\r' || c == '\n') { i++; continue; }
        if (c == '{' || c == '}') break;
        if (c == '\\') {
            if (i + 1 < len && b[i + 1] == '\'') {
                i = MIN(i + 4, len);
            } else {
                break;
            }
        } else {
            i++;
        }
        count--;
    }
    return i;
}

NSAttributedString *_CRRTFAttributedString(const uint8_t *bytes, NSUInteger len) {
    static const struct { const char *word; uint32_t c; } specials[] = {
        { "emdash", 0x2014 }, { "endash", 0x2013 }, { "emspace", 0x2003 }, { "enspace", 0x2002 }, { "bullet", 0x2022 },
        { "lquote", 0x2018 }, { "rquote", 0x2019 }, { "ldblquote", 0x201C }, { "rdblquote", 0x201D }, { "tab", '\t' },
        { "par", '\n' }, { "line", '\n' },
    };
    _CRRTFOut o = { .bold = [NSMutableArray array], .italic = [NSMutableArray array] };
    _CRRTFState cur = { NO, NO, 1 }, stack[64];
    int depth = 0, skipDepth = 0;
    NSUInteger i = 0;
    while (i < len) {
        uint8_t c = bytes[i];
        if (c == '{') {
            if (depth < 64) stack[depth] = cur;
            depth++;
            i++;
            if (skipDepth == 0 && i < len && bytes[i] == '\\') {
                if ((i + 1 < len && bytes[i + 1] == '*') ||
                    (i + 8 <= len && memcmp(bytes + i, "\\fonttbl", 8) == 0) ||
                    (i + 9 <= len && memcmp(bytes + i, "\\colortbl", 9) == 0) ||
                    (i + 11 <= len && memcmp(bytes + i, "\\stylesheet", 11) == 0) ||
                    (i + 5 <= len && memcmp(bytes + i, "\\info", 5) == 0) ||
                    (i + 5 <= len && memcmp(bytes + i, "\\pict", 5) == 0)) {
                    skipDepth = depth;
                }
            }
            continue;
        }
        if (c == '}') {
            if (skipDepth == depth) skipDepth = 0;
            if (depth > 0) {
                depth--;
                if (depth < 64) cur = stack[depth];
            }
            i++;
            continue;
        }
        if (skipDepth > 0) {
            /* an escaped brace does not end the skipped group */
            i += (c == '\\' && i + 1 < len && (bytes[i + 1] == '{' || bytes[i + 1] == '}' || bytes[i + 1] == '\\')) ? 2 : 1;
            continue;
        }
        if (c == '\r' || c == '\n') { i++; continue; }
        if (c != '\\') {
            NSUInteger start = i;
            while (i < len && bytes[i] != '\\' && bytes[i] != '{' && bytes[i] != '}' && bytes[i] != '\r' && bytes[i] != '\n') i++;
            long count = _cr_rtf_utf8_count(bytes + start, i - start);
            if (count >= 0) {
                _cr_rtf_emit(&o, &cur, bytes + start, i - start, (NSUInteger)count);
            } else {
                for (NSUInteger k = start; k < i; k++) _cr_rtf_emit_char(&o, &cur, _cr_rtf_cp1252(bytes[k]));
            }
            continue;
        }
        i++; /* the backslash */
        if (i >= len) break;
        uint8_t next = bytes[i];
        if (!_cr_rtf_is_alpha(next)) {
            i++;
            switch (next) {
            case '\n': case '\r':
                if (next == '\r' && i < len && bytes[i] == '\n') i++;
                _cr_rtf_emit_char(&o, &cur, '\n');
                break;
            case '\\': case '{': case '}':
                _cr_rtf_emit_char(&o, &cur, next);
                break;
            case '\'':
                if (i + 1 < len && _cr_rtf_is_hex(bytes[i]) && _cr_rtf_is_hex(bytes[i + 1])) {
                    char hex[3] = { (char)bytes[i], (char)bytes[i + 1], 0 };
                    _cr_rtf_emit_char(&o, &cur, _cr_rtf_cp1252((uint8_t)strtoul(hex, NULL, 16)));
                    i += 2;
                }
                break;
            case '~': _cr_rtf_emit_char(&o, &cur, 0x00A0); break; /* no-break space */
            case '-': _cr_rtf_emit_char(&o, &cur, 0x00AD); break; /* optional hyphen */
            case '_': _cr_rtf_emit_char(&o, &cur, 0x2011); break; /* no-break hyphen */
            default: break; /* \* outside a group start, \| \: ...: nothing */
            }
            continue;
        }
        char word[32];
        NSUInteger wlen = 0;
        while (i < len && _cr_rtf_is_alpha(bytes[i])) {
            if (wlen < sizeof(word) - 1) word[wlen++] = (char)bytes[i];
            i++;
        }
        word[wlen] = 0;
        BOOL hasParam = NO;
        long param = 0;
        if (i < len && (bytes[i] == '-' || (bytes[i] >= '0' && bytes[i] <= '9'))) {
            hasParam = YES;
            BOOL neg = (bytes[i] == '-');
            if (neg) i++;
            while (i < len && bytes[i] >= '0' && bytes[i] <= '9') {
                if (param < 100000000) param = param * 10 + (bytes[i] - '0');
                i++;
            }
            if (neg) param = -param;
        }
        if (i < len && bytes[i] == ' ') i++; /* the delimiter */
        if (strcmp(word, "b") == 0) {
            cur.bold = (!hasParam || param != 0);
        } else if (strcmp(word, "i") == 0) {
            cur.italic = (!hasParam || param != 0);
        } else if (strcmp(word, "plain") == 0) {
            cur.bold = cur.italic = NO;
        } else if (strcmp(word, "uc") == 0 && hasParam) {
            cur.uc = param < 0 ? 0 : (int)MIN(param, 16L);
        } else if (strcmp(word, "u") == 0 && hasParam) {
            uint32_t code = (uint32_t)(param < 0 ? param + 65536 : param);
            if (code >= 0xD800 && code <= 0xDBFF) {
                if (o.high) { /* two high surrogates in a row */
                    o.high = 0;
                    _cr_rtf_emit_char(&o, &cur, 0xFFFD);
                }
                o.high = code;
            } else if (code >= 0xDC00 && code <= 0xDFFF) {
                uint32_t uc = 0xFFFD;
                if (o.high) uc = 0x10000 + (((o.high - 0xD800) << 10) | (code - 0xDC00));
                o.high = 0;
                _cr_rtf_emit_char(&o, &cur, uc);
            } else {
                _cr_rtf_emit_char(&o, &cur, code);
            }
            i = _cr_rtf_skip_fallback(bytes, i, len, cur.uc);
        } else {
            for (NSUInteger k = 0; k < sizeof(specials) / sizeof(specials[0]); k++) {
                if (strcmp(word, specials[k].word) == 0) {
                    _cr_rtf_emit_char(&o, &cur, specials[k].c);
                    break;
                }
            }
        }
    }
    if (o.high) {
        o.high = 0;
        _cr_rtf_emit_char(&o, &cur, 0xFFFD);
    }
    return _cr_rtf_finish(&o);
}

/* Appends to the credits put together from the options; bold text is recorded in the runs */
static void _cr_about_append(_CRRTFOut *o, NSString *string, BOOL bold) {
    const char *s = string.UTF8String;
    if (!s || !*s) return;
    size_t len = strlen(s);
    NSUInteger n = 0;
    for (size_t i = 0; i < len; i++) {
        uint8_t c = (uint8_t)s[i];
        n += (c & 0xC0) != 0x80; /* a character... */
        n += c >= 0xF0;          /* ... of two UTF-16 units */
    }
    if (bold) _cr_rtf_add_run(o->bold, o->count, n);
    _cr_rtf_write(o, s, len);
    o->count += n;
}

NSAttributedString *_CRAboutCredits(NSDictionary *options) {
    id credits = options[@"Credits"];
    if ([credits isKindOfClass:[NSAttributedString class]] && [credits length] > 0) return credits;
    NSString *creditsStr = [credits isKindOfClass:[NSString class]] ? credits : nil;
    NSString *rtfPath = (!creditsStr.length) ? [[NSBundle mainBundle] pathForResource:@"Credits" ofType:@"rtf"] : nil;
    NSData *rtfData = rtfPath ? [NSData dataWithContentsOfFile:rtfPath] : nil;
    if (rtfData.length > 0) {
        return _CRRTFAttributedString((const uint8_t *)rtfData.bytes, rtfData.length);
    }
    _CRRTFOut o = { .bold = [NSMutableArray array], .italic = [NSMutableArray array] };
    if (creditsStr.length > 0) {
        _cr_about_append(&o, creditsStr, NO);
    } else {
        NSArray *sections = options[@"CreditSections"];
        if ([sections isKindOfClass:[NSArray class]]) {
            for (NSDictionary *section in sections) {
                NSString *title = section[@"title"];
                NSArray *names = section[@"names"];
                if (!title || ![names isKindOfClass:[NSArray class]]) continue;
                _cr_about_append(&o, title, YES);
                _cr_about_append(&o, @"\n\n", NO);
                for (NSString *name in names) {
                    _cr_about_append(&o, @"    ", NO);
                    _cr_about_append(&o, name, NO);
                    _cr_about_append(&o, @"\n", NO);
                }
                _cr_about_append(&o, @"\n", NO);
            }
        }
        _cr_about_append(&o, options[@"License"], NO);
    }
    return _cr_rtf_finish(&o);
}
