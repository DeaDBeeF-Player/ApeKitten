#!/usr/bin/env python3
# Copyright (C) 2026 Oleksiy Yakovenko
# Licensed under the MIT license, see the LICENSE file in the root of this repository.
#
# Generates ApeKitten/Foundation/_CRUtfData.c, the compact Unicode tables of the _CRUtf text functions (case mapping,
# case folding, a few character classes, canonical decompositions), from the Unicode Character Database.
#
# The input is pinned to Unicode 17.0.0 (the version which the case mapping of macOS 27 matches exactly; probed for
# every code point). Fetch it into a scratch directory OUTSIDE the repository:
#
#   mkdir /tmp/ucd17 && cd /tmp/ucd17
#   for f in UnicodeData.txt SpecialCasing.txt CaseFolding.txt; do
#       curl -sfLO https://www.unicode.org/Public/17.0.0/ucd/$f; done
#   python3 -I scripts/gen_unicode_data.py /tmp/ucd17 ApeKitten/Foundation/_CRUtfData.c
#
# (UCD 17.0.0: https://www.unicode.org/Public/17.0.0/ucd/ ; the files are the three above only.) The output is
# deterministic; to check that the committed table is current, regenerate it and run `git diff --exit-code`.
#
# Tables (all sorted, for binary search):
#   range tables   {start, info}: info = delta (signed 21 bits) << 11 | stride2 << 10 | (count - 1); the code points
#                  start, start + stride, ... carry the same delta (simple lower / upper / title mapping, simple fold
#                  where it differs from the lower mapping)
#   special table  {cp, lower, title, upper} offsets into a uint16 pool (a length followed by the units; offset 0 = the
#                  simple mapping applies): the unconditional entries of SpecialCasing.txt
#   full fold      {cp, offset} into the same pool: the F entries of CaseFolding.txt
#   class runs     start | class << 21, a run lasts up to the next start: bits 1 cased (Lu Ll Lt), 2 case ignorable
#                  (Mn Me Cf Lm Sk, U+0027 and U+2019: what macOS does, probed), 4 letter-like (L* N* Mc), 8 mark
#                  (Mn Me), 16 format (Cf)
#   decomposition  {cp, first, second}: canonical single step for cp <= U+30FF (second 0 for a singleton); Hangul
#                  syllables are done by the algorithm in the code

import sys

UCD_VERSION = '17.0.0'
UCD_URL = 'https://www.unicode.org/Public/17.0.0/ucd/'
DECOMP_LIMIT = 0x30FF


def read_unicode_data(path):
    simple_lower, simple_upper, simple_title, gc, decomp = {}, {}, {}, {}, {}
    first = None
    for line in open(path, encoding='utf-8'):
        f = line.rstrip('\n').split(';')
        c = int(f[0], 16)
        if f[1].endswith(', First>'):
            first = c
            continue
        if f[1].endswith(', Last>'):
            for x in range(first, c + 1):
                gc[x] = f[2]
            continue
        gc[c] = f[2]
        if f[12]:
            simple_upper[c] = int(f[12], 16)
        if f[13]:
            simple_lower[c] = int(f[13], 16)
        if f[14]:
            simple_title[c] = int(f[14], 16)
        elif f[12]:
            simple_title[c] = int(f[12], 16)
        d = f[5]
        if d and not d.startswith('<'):
            decomp[c] = [int(x, 16) for x in d.split()]
    return simple_lower, simple_upper, simple_title, gc, decomp


def read_special(path):
    special = {}
    for line in open(path, encoding='utf-8'):
        line = line.split('#')[0].strip()
        if not line:
            continue
        f = [x.strip() for x in line.split(';')]
        if len(f) > 5 and f[4]:
            continue  # conditional (language or context dependent): not used
        c = int(f[0], 16)
        special[c] = tuple([int(x, 16) for x in f[i].split()] for i in (1, 2, 3))
    return special


def read_folding(path):
    common, full, simple = {}, {}, {}
    for line in open(path, encoding='utf-8'):
        line = line.split('#')[0].strip()
        if not line:
            continue
        f = [x.strip() for x in line.split(';')]
        c = int(f[0], 16)
        m = [int(x, 16) for x in f[2].split()]
        if f[1] == 'C':
            common[c] = m[0]
        elif f[1] == 'F':
            full[c] = m
        elif f[1] == 'S':
            simple[c] = m[0]
    return common, full, simple


def build_ranges(deltas):
    """deltas: {cp: delta}. Returns [(start, count, stride, delta)]"""
    out = []
    cps = sorted(deltas)
    i = 0
    while i < len(cps):
        start = cps[i]
        delta = deltas[start]
        count = 1
        stride = 1
        j = i + 1
        while j < len(cps) and count < 1024 and deltas[cps[j]] == delta:
            gap = cps[j] - cps[j - 1]
            if count == 1:
                if gap not in (1, 2):
                    break
                stride = gap
            elif gap != stride:
                break
            count += 1
            j += 1
        out.append((start, count, stride if count > 1 else 1, delta))
        i = j
    return out


def emit_ranges(name, ranges, out):
    out.append('const CRUtfRange %s[] = {' % name)
    line = ''
    for start, count, stride, delta in ranges:
        assert -(1 << 20) <= delta < (1 << 20)
        info = ((delta & 0x1FFFFF) << 11) | ((1 if stride == 2 else 0) << 10) | (count - 1)
        item = '{0x%X,0x%X},' % (start, info)
        if len(line) + len(item) > 110:
            out.append(line)
            line = ''
        line += item
    out.append(line)
    out.append('};')
    out.append('const size_t %s_count = %d;' % (name, len(ranges)))
    out.append('')


def main():
    ucd, dest = sys.argv[1], sys.argv[2]
    lower, upper, title, gc, decomp = read_unicode_data(ucd + '/UnicodeData.txt')
    special = read_special(ucd + '/SpecialCasing.txt')
    common, full, simple = read_folding(ucd + '/CaseFolding.txt')

    out = []
    out.append('/*')
    out.append(' * GENERATED by scripts/gen_unicode_data.py from the Unicode Character Database %s' % UCD_VERSION)
    out.append(' * (%s: UnicodeData.txt, SpecialCasing.txt, CaseFolding.txt). Do not edit; see the script.' % UCD_URL)
    out.append(' * Copyright (C) 2026 Oleksiy Yakovenko. Licensed under the MIT license, see the LICENSE file in the root')
    out.append(' * of this repository. The data is derived from the Unicode Character Database, see')
    out.append(' * https://www.unicode.org/license.txt (Unicode License v3).')
    out.append(' */')
    out.append('')
    out.append('#include "_CRUtfData.h"')
    out.append('')

    # simple mappings (the title table keeps only what differs from the upper table)
    emit_ranges('cr_utf_lower_ranges', build_ranges({c: m - c for c, m in lower.items()}), out)
    emit_ranges('cr_utf_upper_ranges', build_ranges({c: m - c for c, m in upper.items()}), out)
    title_exc = {}
    for c in set(title) | set(upper):
        t = title.get(c, c)
        if t != upper.get(c, c):
            title_exc[c] = t - c
    emit_ranges('cr_utf_title_exc_ranges', build_ranges(title_exc), out)

    # simple fold where it is not the lower mapping
    fold_exc = {}
    for c in set(common) | set(lower):
        f1 = common.get(c, c)
        if f1 != lower.get(c, c):
            fold_exc[c] = f1 - c
    emit_ranges('cr_utf_fold_exc_ranges', build_ranges(fold_exc), out)

    # the pool of special strings
    pool = [0]
    cache = {}

    def put(units):
        key = tuple(units)
        if key in cache:
            return cache[key]
        for u in units:
            assert u < 0x10000
        off = len(pool)
        pool.append(len(units))
        pool.extend(units)
        cache[key] = off
        return off

    special_rows = []
    for c in sorted(special):
        lc, tc, uc = special[c]
        assert c < 0x10000
        sl = [lower.get(c, c)]
        st = [title.get(c, c)]
        su = [upper.get(c, c)]
        row = (c, 0 if lc == sl else put(lc), 0 if tc == st else put(tc), 0 if uc == su else put(uc))
        if row[1] or row[2] or row[3]:
            special_rows.append(row)
    fold_rows = []
    for c in sorted(full):
        assert c < 0x10000
        fold_rows.append((c, put(full[c])))

    out.append('const uint16_t cr_utf_pool[] = {')
    line = ''
    for u in pool:
        item = '%d,' % u
        if len(line) + len(item) > 110:
            out.append(line)
            line = ''
        line += item
    out.append(line)
    out.append('};')
    out.append('')
    out.append('const CRUtfSpecial cr_utf_special[] = {')
    for r in special_rows:
        out.append('{0x%04X,%d,%d,%d},' % r)
    out.append('};')
    out.append('const size_t cr_utf_special_count = %d;' % len(special_rows))
    out.append('')
    out.append('const CRUtfFold cr_utf_full_fold[] = {')
    line = ''
    for r in fold_rows:
        item = '{0x%04X,%d},' % r
        if len(line) + len(item) > 110:
            out.append(line)
            line = ''
        line += item
    out.append(line)
    out.append('};')
    out.append('const size_t cr_utf_full_fold_count = %d;' % len(fold_rows))
    out.append('')

    # character classes
    def klass(c):
        g = gc.get(c)
        if g is None:
            return 0
        k = 0
        if g in ('Lu', 'Ll', 'Lt'):
            k |= 1
        if g in ('Mn', 'Me', 'Cf', 'Lm', 'Sk') or c in (0x27, 0x2019):
            k |= 2
        if g[0] in 'LN' or g == 'Mc':
            k |= 4
        if g in ('Mn', 'Me'):
            k |= 8
        if g == 'Cf':
            k |= 16
        return k

    runs = []
    prev = 0
    for c in range(0x110000):
        k = klass(c)
        if k != prev:
            runs.append(c | (k << 21))
            prev = k
    out.append('const uint32_t cr_utf_class_runs[] = {')
    line = ''
    for r in runs:
        item = '0x%X,' % r
        if len(line) + len(item) > 110:
            out.append(line)
            line = ''
        line += item
    out.append(line)
    out.append('};')
    out.append('const size_t cr_utf_class_runs_count = %d;' % len(runs))
    out.append('')

    # canonical decompositions, one step
    rows = []
    for c in sorted(decomp):
        if c > DECOMP_LIMIT:
            continue
        d = decomp[c]
        assert len(d) in (1, 2) and all(x < 0x10000 for x in d)
        rows.append((c, d[0], d[1] if len(d) == 2 else 0))
    out.append('const CRUtfDecomp cr_utf_decomp[] = {')
    line = ''
    for r in rows:
        item = '{0x%X,0x%X,0x%X},' % r
        if len(line) + len(item) > 110:
            out.append(line)
            line = ''
        line += item
    out.append(line)
    out.append('};')
    out.append('const size_t cr_utf_decomp_count = %d;' % len(rows))
    out.append('')

    open(dest, 'w', encoding='utf-8').write('\n'.join(out))


main()
