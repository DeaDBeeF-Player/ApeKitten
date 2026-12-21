/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The generated Unicode tables of _CRUtfText.c (see scripts/gen_unicode_data.py for the layout and the source).
 * Internal: not a public header.
 */

#ifndef APEKITTEN_FOUNDATION_CRUTFDATA_H
#define APEKITTEN_FOUNDATION_CRUTFDATA_H

#include <stddef.h>
#include <stdint.h>

typedef struct CRUtfRange {
    uint32_t start;
    uint32_t info; /* delta (signed 21 bits) << 11 | stride2 << 10 | (count - 1) */
} CRUtfRange;

typedef struct CRUtfSpecial {
    uint16_t cp;
    uint16_t lower, title, upper; /* offsets into cr_utf_pool; 0 = the simple mapping */
} CRUtfSpecial;

typedef struct CRUtfFold {
    uint16_t cp;
    uint16_t offset;
} CRUtfFold;

typedef struct CRUtfDecomp {
    uint16_t cp, first, second;
} CRUtfDecomp;

#define CR_UTF_CLASS_CASED 1u
#define CR_UTF_CLASS_IGNORABLE 2u
#define CR_UTF_CLASS_LETTER 4u
#define CR_UTF_CLASS_MARK 8u
#define CR_UTF_CLASS_FORMAT 16u

extern const CRUtfRange cr_utf_lower_ranges[];
extern const size_t cr_utf_lower_ranges_count;
extern const CRUtfRange cr_utf_upper_ranges[];
extern const size_t cr_utf_upper_ranges_count;
extern const CRUtfRange cr_utf_title_exc_ranges[];
extern const size_t cr_utf_title_exc_ranges_count;
extern const CRUtfRange cr_utf_fold_exc_ranges[];
extern const size_t cr_utf_fold_exc_ranges_count;
extern const uint16_t cr_utf_pool[];
extern const CRUtfSpecial cr_utf_special[];
extern const size_t cr_utf_special_count;
extern const CRUtfFold cr_utf_full_fold[];
extern const size_t cr_utf_full_fold_count;
extern const uint32_t cr_utf_class_runs[];
extern const size_t cr_utf_class_runs_count;
extern const CRUtfDecomp cr_utf_decomp[];
extern const size_t cr_utf_decomp_count;

#endif /* APEKITTEN_FOUNDATION_CRUTFDATA_H */
