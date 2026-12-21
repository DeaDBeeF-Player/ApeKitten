/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRUtf.h: a small UTF-8 / UTF-16 engine (plain C99, no dependencies) for Foundation. Strings stay UTF-8 in memory;
 * the UTF-16 view of Cocoa (lengths, indices, ranges, unichar) is computed from them. Every function takes explicit
 * lengths (NUL bytes are ordinary characters) and never reads outside [s, s + n).
 *
 * DECODING POLICY (the Unicode recommendation "maximal subpart", also what WHATWG and ICU do): input is decoded
 * strictly, and every maximal subpart of an ill-formed sequence is replaced by ONE U+FFFD. A maximal subpart is the
 * longest prefix of the bytes at that position which is the beginning of some well-formed sequence (Unicode Table 3-7),
 * and at least one byte. So:
 *   - a lone continuation byte (80..BF), an overlong lead (C0, C1), F5..FF: one byte, one U+FFFD;
 *   - E0 80 80: E0 alone is a subpart (80 is not allowed after E0), then 80 and 80 are two more: 3 x U+FFFD;
 *   - ED A0 80 (a UTF-16 surrogate): 3 x U+FFFD; F4 90 80 80 (> U+10FFFF): 4 x U+FFFD;
 *   - a sequence cut short by the end of the data or by a byte which cannot continue it: the bytes up to there, one
 *     U+FFFD (E2 82 at the end: 1 x U+FFFD; E2 82 41: U+FFFD, then 'A').
 * Noncharacters (U+FFFE, U+FFFF, U+xFFFE/U+xFFFF, U+FDD0..U+FDEF) and U+0000 are well-formed and accepted unchanged.
 * Every function below which counts or converts uses this same segmentation, so lengths and indices agree with each
 * other and with cr_utf8_sanitize(): the UTF-16 view of a string is the UTF-16 view of its sanitized form.
 *
 * KNOWN LIMITATION: UTF-8 cannot store an unpaired UTF-16 surrogate (U+D800..U+DFFF). cr_utf16_to_utf8() therefore
 * maps each unpaired surrogate to U+FFFD (3 bytes).
 *
 * UTF-16 INDEXES: a UTF-16 index inside the pair of an astral character (it points at the low half) is valid; the
 * lookups report it with `mid_pair`. A UTF-16 range which cuts a pair: see cr_utf8_substring_utf16_*().
 *
 * THREAD SAFETY: the functions are reentrant and use no globals. A CRUtfIndex is built once by cr_utf_index_build();
 * after that it is immutable, and any number of threads may use it at once (together with the unchanged bytes it was
 * built for). The only state which changes during lookups is the optional CRUtfCursor (the last-access cache), which
 * belongs to one thread at a time (or pass NULL). If the bytes change, the index is stale: free it and build a new one.
 * (Differing from a cache inside the index on purpose: a cache in the shared struct would be a data race.)
 */

#ifndef APEKITTEN_FOUNDATION_CRUTF_H
#define APEKITTEN_FOUNDATION_CRUTF_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define CR_UTF_REPLACEMENT 0xFFFDu

/* ---- decoding and validation ---- */

/* Decodes one character at s (n >= 1; for n == 0 it returns 0 and leaves *cp alone). Returns the bytes consumed (>= 1,
   <= 4, <= n); *cp is the code point, or U+FFFD for an ill-formed subpart (policy above). */
size_t cr_utf8_decode(const char *s, size_t n, uint32_t *cp);
/* The same; *valid is 1 for a well-formed character, 0 for a substituted subpart. */
size_t cr_utf8_decode_ex(const char *s, size_t n, uint32_t *cp, int *valid);

/* 1 when all n bytes are well-formed UTF-8 (the empty string is), else 0 */
int cr_utf8_validate(const char *s, size_t n);
/* 1 when all n bytes are below 0x80 (word at a time) */
int cr_utf8_is_ascii(const char *s, size_t n);

/* The length in bytes of the sanitized form: every ill-formed subpart becomes the 3 bytes of U+FFFD. */
size_t cr_utf8_sanitize_len(const char *s, size_t n);
/* Copies the sanitized form into out when `cap` >= the returned length (nothing is written otherwise, nor when out is
   NULL: the size query). Returns the length. out may not overlap s. No NUL is added. */
size_t cr_utf8_sanitize(const char *s, size_t n, char *out, size_t cap);
/* malloc'd sanitized copy, NUL-terminated (the NUL is not counted); NULL when out of memory. *outlen (may be NULL)
   is the length without the NUL. Free with free(). */
char *cr_utf8_sanitize_alloc(const char *s, size_t n, size_t *outlen);

/* ---- lengths and conversion ---- */

/* The number of UTF-16 units: 4-byte sequences count 2, a substituted subpart 1, everything else 1 */
size_t cr_utf8_utf16_len(const char *s, size_t n);

/* UTF-8 -> UTF-16 (host byte order, uint16_t units). Returns the number of units needed. Writes only when out != NULL
   and cap >= that number (so a NULL out is the size query, and a too small buffer is left untouched). */
size_t cr_utf8_to_utf16(const char *s, size_t n, uint16_t *out, size_t cap);
/* UTF-16 -> UTF-8, same conventions (sizes in bytes). An unpaired surrogate becomes U+FFFD (the limitation above). */
size_t cr_utf16_to_utf8(const uint16_t *s, size_t n, char *out, size_t cap);

/* ---- UTF-16 <-> byte index conversion ---- */

/* Built by cr_utf_index_build(); treat the fields as read-only. Checkpoints: entry k describes the first character
   which starts at a UTF-16 index >= 64 * k: its byte offset and whether it starts one unit late (the previous
   character was a pair which straddles the checkpoint). A string with only ASCII has no table: index == byte offset. */
typedef struct CRUtfIndex {
    size_t byte_len;
    size_t utf16_len;
    int ascii;
    uint32_t *checkpoints;   /* byte offsets; NULL when ascii */
    uint8_t *skew;           /* 0 or 1 per checkpoint (see above) */
    size_t checkpoint_count;
} CRUtfIndex;

/* Per-thread last-access cache: the UTF-16 index and byte offset of the last character start found. Initialise with
   cr_utf_cursor_reset() (or zeroed memory); it speeds up sequential access and is optional (NULL). */
typedef struct CRUtfCursor {
    size_t utf16;
    size_t byte;
} CRUtfCursor;
void cr_utf_cursor_reset(CRUtfCursor *cursor);

/* Builds the index of the n bytes at s (one pass). Returns 1; 0 when out of memory or n does not fit in 32 bits
   (n > UINT32_MAX: checkpoints are uint32). On 0 the struct is zeroed (and ascii-less: do not use it). The ASCII case
   allocates nothing. */
int cr_utf_index_build(CRUtfIndex *idx, const char *s, size_t n);
void cr_utf_index_free(CRUtfIndex *idx);

/* The byte offset of the character which holds UTF-16 index u16 (0 <= u16 <= utf16_len; u16 == utf16_len gives
   byte_len). *mid_pair (may be NULL) is 1 when u16 is the low half of an astral character: the returned offset is the
   start of that character. For u16 > utf16_len returns SIZE_MAX. Amortised O(1) (at most ~64 units of scanning). */
size_t cr_utf_index_byte_of_utf16(const CRUtfIndex *idx, const char *s, size_t n, CRUtfCursor *cursor, size_t u16,
                                  int *mid_pair);
/* The UTF-16 index of the character which holds byte offset `byte` (clamped to byte_len, which gives utf16_len).
   *on_boundary (may be NULL) is 0 when `byte` is inside a character (continuation bytes of a sequence, or of a
   substituted subpart); the result is then the index of that character's start. */
size_t cr_utf_index_utf16_of_byte(const CRUtfIndex *idx, const char *s, size_t n, CRUtfCursor *cursor, size_t byte,
                                  int *on_boundary);
/* The UTF-16 code unit at index u16: for an astral character the high half at its start index and the low half at the
   next one; U+FFFD for a substituted subpart. 0 when u16 >= utf16_len (check the length first: 0 is also U+0000). */
uint16_t cr_utf_unichar_at(const CRUtfIndex *idx, const char *s, size_t n, CRUtfCursor *cursor, size_t u16);

/* ---- substrings by UTF-16 range ---- */

/* The bytes of the whole characters inside the UTF-16 range [loc, loc + len). Returns 1 and sets [*byte_start,
   *byte_start + *byte_len) (a subrange of the ORIGINAL bytes: ill-formed subparts, if any, are raw there; sanitize it
   if needed), or 0 when the range is outside the string (loc + len > utf16_len, overflow included). A range which cuts
   an astral pair leaves the cut half out of the bytes: *head_cut is 1 when the range starts with the low half of a
   pair, *tail_cut is 1 when it ends with the high half of a pair (both may be NULL). len == 0 gives an empty range. */
int cr_utf8_substring_utf16_bytes(const CRUtfIndex *idx, const char *s, size_t n, CRUtfCursor *cursor, size_t loc,
                                  size_t len, size_t *byte_start, size_t *byte_len, int *head_cut, int *tail_cut);
/* The materialising variant: the substring as valid UTF-8, where a cut half of a pair is U+FFFD (so the UTF-16 length
   of the result equals len, and ill-formed subparts are substituted). Returns the bytes needed, SIZE_MAX for a range
   outside the string. Writes only when out != NULL and cap >= the bytes needed (out NULL: size query). No NUL. */
size_t cr_utf8_substring_utf16(const CRUtfIndex *idx, const char *s, size_t n, CRUtfCursor *cursor, size_t loc,
                               size_t len, char *out, size_t cap);

/* ---- Unicode text: case mapping, folding, comparison, search (_CRUtfText.c, N189e) ----
 *
 * Follows macOS (probed against Foundation of macOS 27; Unicode 17.0.0 data, see scripts/gen_unicode_data.py), not the
 * letter of the standards, where they differ. All text is UTF-8; ill-formed input is sanitized as above. No locale:
 * the "localized" operations are those of the default locale en_US (and of every locale which has no tailoring).
 * NOT done: language specific case rules (Turkish, Lithuanian, Azeri), canonical reordering of combining marks (so
 * "a\u0323\u0301" and "a\u0301\u0323" differ), canonical decompositions above U+30FF (compatibility ideographs,
 * Hebrew presentation forms), width insensitivity, and the full collation: the localized orders approximate the
 * Unicode root collation for Latin, Greek, Cyrillic and the common punctuation (see cr_utf8_collate). */

#define CR_UTF_CASE_LOWER 0
#define CR_UTF_CASE_UPPER 1
#define CR_UTF_CASE_CAPITALIZED 2

/* The full case mapping of the n bytes at s (lowerCase / upperCase / capitalizedString of Foundation): the
   unconditional SpecialCasing expansions (ß -> SS, ŉ -> ʼN), the final sigma rule of lowercasing (Σ -> ς at the end of
   a word), and for CAPITALIZED the first letter of each word is titlecased (ǆ -> ǅ, ß -> Ss) and the others are
   lowercased; a word starts after anything which is not a cased letter, apostrophes, combining marks and format
   characters not counting. malloc'd, NUL terminated; NULL when out of memory. *outlen (may be NULL) is the length
   without the NUL. Free with free(). */
char *cr_utf8_case_map_alloc(const char *s, size_t n, int mode, size_t *outlen);

/* Simple (one code point to one) mappings of the UCD, and the class bits of a code point (CR_UTF_CLASS_* in
   _CRUtfData.h; mainly for tests) */
uint32_t cr_unicode_simple_lower(uint32_t cp);
uint32_t cr_unicode_simple_upper(uint32_t cp);
uint32_t cr_unicode_simple_title(uint32_t cp);
unsigned cr_unicode_class(uint32_t cp);
/* Full case folding (CaseFolding.txt C and F): up to 3 code points into out; returns the count */
size_t cr_unicode_fold(uint32_t cp, uint32_t out[3]);
/* Full canonical decomposition without reordering, Hangul included: up to 8 code points into out; returns the count
   (1 when the code point does not decompose) */
size_t cr_unicode_decompose(uint32_t cp, uint32_t out[8]);

/* Options of cr_utf8_compare() and cr_utf8_search(); the values are those of NSStringCompareOptions */
#define CR_UTF_COMPARE_CASE_INSENSITIVE 1u
#define CR_UTF_COMPARE_LITERAL 2u
#define CR_UTF_COMPARE_BACKWARDS 4u       /* search only */
#define CR_UTF_COMPARE_ANCHORED 8u        /* search only */
#define CR_UTF_COMPARE_NUMERIC 64u        /* compare only */
#define CR_UTF_COMPARE_DIACRITIC_INSENSITIVE 128u
#define CR_UTF_COMPARE_FOLD_SUPPLEMENTARY 0x10000u /* case folding includes characters beyond the BMP */

/* Foundation's compare:options: (-1, 0, 1). Without LITERAL the strings are compared by canonical decomposition, as
   code points (not UTF-16 units: U+10000 sorts after U+FFFF); LITERAL compares the UTF-16 units as they are.
   CASE_INSENSITIVE folds with the full case folding (ß = ss, ﬁ = fi), but as macOS does for the non-localized
   compare, only characters of the BMP, unless FOLD_SUPPLEMENTARY is given (the localized compares do). NUMERIC compares
   runs of ASCII digits by value ("a2" < "a10", "a02" = "a2"). DIACRITIC_INSENSITIVE drops combining marks. */
int cr_utf8_compare(const char *a, size_t an, const char *b, size_t bn, unsigned options);

#define CR_UTF_COLLATE_CASE_INSENSITIVE 1u
#define CR_UTF_COLLATE_NUMERIC 2u /* localizedStandardCompare: digit runs by value, more leading zeros last */

/* localizedCompare: and its relatives (-1, 0, 1): primary differences first (whitespace and punctuation in the order
   of the Unicode root collation, then digits, then letters by base letter, case and accents ignored), then accents
   (acute < grave < breve < circumflex < ... < macron), then case (lowercase first) unless CASE_INSENSITIVE */
int cr_utf8_collate(const char *a, size_t an, const char *b, size_t bn, unsigned flags);

/* Foundation's rangeOfString:options: on UTF-8 (options: CASE_INSENSITIVE, LITERAL, BACKWARDS, ANCHORED,
   DIACRITIC_INSENSITIVE, FOLD_SUPPLEMENTARY; no NUMERIC). A match starts and ends at character boundaries of the
   haystack, so "e" is not found in "é", nor in "e" + U+0301 (unless DIACRITIC_INSENSITIVE); an empty needle is not
   found. Returns 1 and the byte range of the match, or 0. */
int cr_utf8_search(const char *h, size_t hn, const char *t, size_t tn, unsigned options, size_t *byte_start,
                   size_t *byte_len);

#ifdef __cplusplus
}
#endif

#endif /* APEKITTEN_FOUNDATION_CRUTF_H */
