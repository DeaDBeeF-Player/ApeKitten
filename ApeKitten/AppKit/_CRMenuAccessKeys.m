/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* Access keys chosen from the titles of menu items: see _CRMenuAccessKeys.h */

#import "_CRMenuAccessKeys.h"
#import "../Foundation/_CRUtf.h"
#include <stdlib.h>

/* --- Characters --- */

typedef enum {
    CR_AK_NONE = 0, /* no letter which a key types */
    CR_AK_DIGIT,
    CR_AK_LATIN,
    CR_AK_GREEK,
    CR_AK_CYRILLIC,
    CR_AK_ARMENIAN,
    CR_AK_HEBREW,
    CR_AK_ARABIC,
    CR_AK_GEORGIAN,
    CR_AK_OTHER /* + the block of 256 characters, which is near enough to a script */
} _CRAccessKeyScript;

typedef struct {
    uint32_t key;      /* as it is shown */
    uint32_t folded;   /* the same for upper and lower case */
    int script;
    BOOL startsWord;
    NSUInteger position;
} _CRAccessKeyCandidate;

static uint32_t _cr_ak_fold(uint32_t c) {
    return cr_unicode_simple_lower(cr_unicode_simple_upper(c));
}

static int _cr_ak_script(uint32_t c) {
    if ([NSCharacterSet.decimalDigitCharacterSet longCharacterIsMember:c]) return CR_AK_DIGIT;
    if (![NSCharacterSet.letterCharacterSet longCharacterIsMember:c]) return CR_AK_NONE;
    if (c < 0x250 || (c >= 0x1E00 && c < 0x1F00)) return CR_AK_LATIN;
    if ((c >= 0x370 && c < 0x400) || (c >= 0x1F00 && c < 0x2000)) return CR_AK_GREEK;
    if (c >= 0x400 && c < 0x530) return CR_AK_CYRILLIC;
    if (c >= 0x530 && c < 0x590) return CR_AK_ARMENIAN;
    if (c >= 0x590 && c < 0x600) return CR_AK_HEBREW;
    if (c >= 0x600 && c < 0x780) return CR_AK_ARABIC;
    if ((c >= 0x10A0 && c < 0x1100) || (c >= 0x1C90 && c < 0x1CC0)) return CR_AK_GEORGIAN;
    /* Written with an input method: Hangul, the signs of East Asia from the radicals to the ideographs, compatibility and
       halfwidth forms, and the planes of the rare ideographs */
    if ((c >= 0x1100 && c < 0x1200) || (c >= 0x2E80 && c < 0xA4D0) || (c >= 0xA960 && c < 0xA980) ||
        (c >= 0xAC00 && c < 0xD800) || (c >= 0xF900 && c < 0xFB00) || (c >= 0xFF00 && c < 0xFFF0) ||
        (c >= 0x1AFF0 && c < 0x1B300) || (c >= 0x20000 && c < 0x40000)) {
        return CR_AK_NONE;
    }
    return CR_AK_OTHER + (int)(c >> 8);
}

/* The one character for a letter and its combining marks, 0 if there is none */
static uint32_t _cr_ak_compose(const uint32_t *sequence, size_t length) {
    static const uint32_t ranges[][2] = { { 0xC0, 0x24F }, { 0x386, 0x3CE }, { 0x400, 0x4FF }, { 0x1E00, 0x1FFF } };
    for (size_t i = 0; i < sizeof(ranges) / sizeof(ranges[0]); i++) {
        for (uint32_t c = ranges[i][0]; c <= ranges[i][1]; c++) {
            uint32_t parts[8];
            size_t count = cr_unicode_decompose(c, parts);
            if (count != length) continue;
            size_t same = 0;
            while (same < count && parts[same] == sequence[same]) same++;
            if (same == count) return c;
        }
    }
    return 0;
}

static uint32_t _cr_ak_code_point(NSString *text, NSUInteger at, NSUInteger *length) {
    unichar high = [text characterAtIndex:at];
    *length = 1;
    if (high >= 0xD800 && high < 0xDC00 && at + 1 < text.length) {
        unichar low = [text characterAtIndex:at + 1];
        if (low >= 0xDC00 && low < 0xE000) {
            *length = 2;
            return 0x10000 + (((uint32_t)high - 0xD800) << 10) + (low - 0xDC00);
        }
    }
    return high;
}

static NSString *_cr_ak_string(uint32_t c) {
    unichar units[2] = { (unichar)c, 0 };
    if (c >= 0x10000) {
        units[0] = (unichar)(0xD800 + ((c - 0x10000) >> 10));
        units[1] = (unichar)(0xDC00 + ((c - 0x10000) & 0x3FF));
    }
    return [NSString stringWithCharacters:units length:c >= 0x10000 ? 2 : 1];
}

/* --- Titles --- */

/* All letters and digits of the title, in order. out has room for title.length. */
static size_t _cr_ak_candidates(NSString *title, _CRAccessKeyCandidate *out) {
    NSCharacterSet *marks = NSCharacterSet.nonBaseCharacterSet;
    size_t count = 0;
    BOOL inWord = NO;
    NSUInteger at = 0, end = title.length;
    while (at < end) {
        NSUInteger start = at, length;
        uint32_t sequence[8];
        size_t parts = 1;
        sequence[0] = _cr_ak_code_point(title, at, &length);
        at += length;
        while (at < end) {
            uint32_t mark = _cr_ak_code_point(title, at, &length);
            if (![marks longCharacterIsMember:mark]) break;
            if (parts < 8) sequence[parts++] = mark;
            at += length;
        }
        uint32_t c = sequence[0];
        if ([marks longCharacterIsMember:c]) continue; /* a mark without a letter */
        int script = _cr_ak_script(c);
        if (script == CR_AK_NONE) {
            /* (an apostrophe belongs to its word: "Don't"; so does a letter which cannot be a key) */
            BOOL letter = [NSCharacterSet.letterCharacterSet longCharacterIsMember:c];
            inWord = letter || (inWord && (c == '\'' || c == 0x2019));
            continue;
        }
        if (parts > 1) c = _cr_ak_compose(sequence, parts) ?: c;
        _CRAccessKeyCandidate *candidate = &out[count++];
        candidate->key = cr_unicode_simple_upper(c);
        candidate->folded = _cr_ak_fold(c);
        candidate->script = script;
        candidate->startsWord = !inWord;
        candidate->position = start;
        inWord = YES;
    }
    return count;
}

NSArray<NSString *> *_CRMenuAccessKeysForTitles(NSArray<NSString *> *titles, NSUInteger *positions) {
    NSMutableArray<NSString *> *keys = [NSMutableArray arrayWithCapacity:titles.count];
    uint32_t *taken = calloc(titles.count + 1, sizeof(uint32_t));
    size_t takenCount = 0;
    NSUInteger index = 0;
    for (NSString *title in titles) {
        _CRAccessKeyCandidate *candidates = calloc(title.length + 1, sizeof(_CRAccessKeyCandidate));
        size_t count = _cr_ak_candidates(title, candidates);
        int script = CR_AK_LATIN;
        for (size_t i = 0; i < count; i++) {
            if (candidates[i].script == CR_AK_DIGIT) continue;
            script = candidates[i].script;
            break;
        }
        const _CRAccessKeyCandidate *best = NULL;
        int bestRank = 0;
        for (size_t i = 0; i < count; i++) {
            const _CRAccessKeyCandidate *candidate = &candidates[i];
            BOOL own = candidate->script == script || candidate->script == CR_AK_DIGIT;
            int rank = (own ? 0 : 3) + (i == 0 ? 0 : candidate->startsWord ? 1 : 2);
            if (best && rank >= bestRank) continue;
            size_t t = 0;
            while (t < takenCount && taken[t] != candidate->folded) t++;
            if (t < takenCount) continue;
            best = candidate;
            bestRank = rank;
        }
        if (best) taken[takenCount++] = best->folded;
        [keys addObject:best ? _cr_ak_string(best->key) : @""];
        if (positions) positions[index] = best ? best->position : (NSUInteger)NSNotFound;
        index++;
        free(candidates);
    }
    free(taken);
    return keys;
}

NSInteger _CRMenuAccessKeyIndex(NSArray<NSString *> *keys, uint32_t character) {
    if (character == 0) return -1;
    uint32_t wanted = _cr_ak_fold(character);
    NSInteger index = 0;
    for (NSString *key in keys) {
        NSUInteger length;
        if (key.length > 0 && _cr_ak_fold(_cr_ak_code_point(key, 0, &length)) == wanted) return index;
        index++;
    }
    return -1;
}
