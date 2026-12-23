/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Suite stringunicode: the NSString methods on text beyond ASCII:lowercaseString, uppercaseString,
 * capitalizedString and the localized variants, caseInsensitiveCompare:, compare:options:, localizedCompare:,
 * localizedCaseInsensitiveCompare:, localizedStandardCompare: and rangeOfString:options:. Every expected value was
 * printed by a probe program against Apple's Foundation on macOS 27 (this file also builds and passes there); the
 * engine and its table-driven tests are in test_utf_text.c. The typical uses of applications are here as well:
 * uppercasing the values of text fields, telling a letter key from another key (lowercase != uppercase), and sorting
 * file names and names of items for display.
 */

#import <Foundation/Foundation.h>
#import <string.h>
#import "test_harness.h"

#define EQ(a, b) ([(a) isEqualToString:(b)])

static NSComparisonResult cmp_of(NSString *a, NSString *b) {
    return [a compare:b];
}

/* A key is a letter iff its lowercase differs from its uppercase (how keyboard shortcut editors tell it) */
static BOOL is_letter_key(NSString *key) {
    return ![[key lowercaseString] isEqualToString:[key uppercaseString]];
}

static void test_stringunicode_case_methods(void) {
    ASSERT_TRUE(EQ([@"\u0424\u0430\u0439\u043B" lowercaseString], @"\u0444\u0430\u0439\u043B"));
    ASSERT_TRUE(EQ([@"\u0444\u0430\u0439\u043B" uppercaseString], @"\u0424\u0410\u0419\u041B"));
    ASSERT_TRUE(EQ([@"\u0444\u0430\u0439\u043B" capitalizedString], @"\u0424\u0430\u0439\u043B"));
    ASSERT_TRUE(EQ([@"\u03A9\u03BC\u03AD\u03B3\u03B1" uppercaseString], @"\u03A9\u039C\u0388\u0393\u0391"));
    ASSERT_TRUE(EQ([@"\u00C9COLE \u00C0 \u00D1" lowercaseString], @"\u00E9cole \u00E0 \u00F1"));
    ASSERT_TRUE(EQ([@"\u00FF" uppercaseString], @"\u0178"));
    ASSERT_TRUE(EQ([@"\u01C5" lowercaseString], @"\u01C6"));
    ASSERT_TRUE(EQ([@"\u01C5" uppercaseString], @"\u01C4"));
    ASSERT_TRUE(EQ([@"\u01C6" capitalizedString], @"\u01C5"));
    /* the special cases which change the length (macOS has the full mapping, ß -> SS) */
    ASSERT_TRUE(EQ([@"stra\u00DF" "e" uppercaseString], @"STRASSE"));
    ASSERT_TRUE(EQ([@"stra\u00DF" "e" lowercaseString], @"stra\u00DF" "e"));
    ASSERT_TRUE(EQ([@"stra\u00DF" "e" capitalizedString], @"Stra\u00DF" "e"));
    ASSERT_TRUE(EQ([@"\u00DF" capitalizedString], @"Ss"));
    ASSERT_EQ([[@"\u00DF" uppercaseString] length], 2);
    ASSERT_TRUE(EQ([@"\u01F0" uppercaseString], @"J\u030C"));
    ASSERT_TRUE(EQ([@"\uFB01" uppercaseString], @"FI"));
    ASSERT_TRUE(EQ([@"\uFB01" capitalizedString], @"Fi"));
    ASSERT_TRUE(EQ([@"\u0149" uppercaseString], @"\u02BCN"));
    ASSERT_TRUE(EQ([@"\u0390" uppercaseString], @"\u0399\u0308\u0301"));
    ASSERT_TRUE(EQ([@"\u1F80" uppercaseString], @"\u1F08\u0399"));
    ASSERT_TRUE(EQ([@"\u1F80" capitalizedString], @"\u1F88"));
    /* Turkish dotted capital I, in the locale of macOS here (en_US): i + U+0307, and the dotless i uppercases to I */
    ASSERT_TRUE(EQ([@"\u0130" lowercaseString], @"i\u0307"));
    ASSERT_TRUE(EQ([@"\u0130" uppercaseString], @"\u0130"));
    ASSERT_TRUE(EQ([@"\u0131" uppercaseString], @"I"));
    ASSERT_TRUE(EQ([@"I" lowercaseString], @"i"));
    ASSERT_TRUE(EQ([@"\u212A" lowercaseString], @"k"));   /* Kelvin sign */
    /* the final sigma */
    ASSERT_TRUE(EQ([@"\u039F\u0394\u039F\u03A3" lowercaseString], @"\u03BF\u03B4\u03BF\u03C2"));
    ASSERT_TRUE(EQ([@"\u03A3\u0391\u03A3 \u03A3\u0391\u03A3" lowercaseString], @"\u03C3\u03B1\u03C2 \u03C3\u03B1\u03C2"));
    ASSERT_TRUE(EQ([@"\u03A3" lowercaseString], @"\u03C3"));
    ASSERT_TRUE(EQ([@"\u03A3\u0391\u03A3" capitalizedString], @"\u03A3\u03B1\u03C2"));
    /* supplementary plane: Deseret, U+10400 and U+10428 (2 UTF-16 units each) */
    ASSERT_TRUE(EQ([@"\U00010428" uppercaseString], @"\U00010400"));
    ASSERT_TRUE(EQ([@"\U00010400" lowercaseString], @"\U00010428"));
    ASSERT_TRUE(EQ([@"a\U00010428" uppercaseString], @"A\U00010400"));
    ASSERT_EQ([[@"\U00010428" uppercaseString] length], 2);
    /* the Cherokee small letters uppercase to the capitals (U+AB70 -> U+13A0) */
    ASSERT_TRUE(EQ([@"\uAB70" uppercaseString], @"\u13A0"));
    ASSERT_TRUE(EQ([@"\u13A0" lowercaseString], @"\uAB70"));
    /* capitalizing: words start after anything which is not a (cased) letter, apostrophes and marks do not count */
    ASSERT_TRUE(EQ([@"hello world-foo bar_baz 2nd o'neil" capitalizedString], @"Hello World-Foo Bar_Baz 2Nd O'neil"));
    ASSERT_TRUE(EQ([@"HELLO WORLD" capitalizedString], @"Hello World"));
    ASSERT_TRUE(EQ([@"\u00E9cole normale" capitalizedString], @"\u00C9cole Normale"));
    ASSERT_TRUE(EQ([@"\u043C\u043E\u0439 \u0442\u0440\u0435\u043A" capitalizedString], @"\u041C\u043E\u0439 \u0422\u0440\u0435\u043A"));
    /* unchanged: no case, ASCII, the empty string */
    ASSERT_TRUE(EQ([@"\u65E5\u672C\u8A9E 123" uppercaseString], @"\u65E5\u672C\u8A9E 123"));
    ASSERT_TRUE(EQ([@"Hello, World!" uppercaseString], @"HELLO, WORLD!"));
    ASSERT_TRUE(EQ([@"" uppercaseString], @""));
    ASSERT_TRUE(EQ([@"" capitalizedString], @""));
    /* the localized variants are those of the default locale (en_US) */
    ASSERT_TRUE(EQ([@"\u0444\u0430\u0439\u043B" localizedUppercaseString], @"\u0424\u0410\u0419\u041B"));
    ASSERT_TRUE(EQ([@"\u0424\u0410\u0419\u041B" localizedLowercaseString], @"\u0444\u0430\u0439\u043B"));
    ASSERT_TRUE(EQ([@"\u0444\u0430\u0439\u043B" localizedCapitalizedString], @"\u0424\u0430\u0439\u043B"));
    ASSERT_TRUE(EQ([@"stra\u00DF" "e" localizedUppercaseString], @"STRASSE"));
    ASSERT_TRUE(EQ([@"\u0391\u03A3" localizedLowercaseString], @"\u03B1\u03C2"));
    /* mutable strings and heap strings behave the same */
    NSMutableString *m = [NSMutableString stringWithString:@"\u0444\u0430\u0439\u043B"];
    ASSERT_TRUE(EQ([m uppercaseString], @"\u0424\u0410\u0419\u041B"));
    NSString *heap = [NSString stringWithFormat:@"%@", @"\u00E9"];
    ASSERT_TRUE(EQ([heap uppercaseString], @"\u00C9"));
}

/* An "uppercase" action on the values of text fields (tags of audio files, say) */
static void test_stringunicode_uppercase_of_field_values(void) {
    ASSERT_TRUE(EQ([@"\u041C\u043E\u0439 \u0442\u0440\u0435\u043A" uppercaseString], @"\u041C\u041E\u0419 \u0422\u0420\u0415\u041A"));
    ASSERT_TRUE(EQ([@"\u0411\u0443\u043A\u0432\u0430 \u00E9" uppercaseString], @"\u0411\u0423\u041A\u0412\u0410 \u00C9"));
    ASSERT_TRUE(EQ([@"na\u00EFve caf\u00E9 \u2013 \u0394\u03B9\u03B1\u03BB\u03BF\u03B3\u03BF\u03C2" uppercaseString],
                   @"NA\u00CFVE CAF\u00C9 \u2013 \u0394\u0399\u0391\u039B\u039F\u0393\u039F\u03A3"));
    ASSERT_TRUE(EQ([@"\u0141\u00F3d\u017A" uppercaseString], @"\u0141\u00D3D\u0179"));
    ASSERT_TRUE(EQ([@"Ma\u00DFe" uppercaseString], @"MASSE"));
}

/* Letter detection of a key: lowercase != uppercase, for Latin, Cyrillic, Greek, the supplementary plane, ... */
static void test_stringunicode_key_letter_detection(void) {
    NSArray *letters = @[ @"a", @"Z", @"\u0436", @"\u0416", @"\u0451", @"\u00E9", @"\u00DF", @"\u03C2", @"\u03B1", @"\u03A3",
                          @"\u01C6", @"\u01C5", @"\U00010428", @"\U00010400", @"\u0131", @"\u0130", @"\u0149", @"\u00E5",
                          @"\u0153", @"\u2160" /* a Roman numeral has a lowercase form: macOS says letter */ ];
    for (NSString *key in letters) ASSERT_TRUE(is_letter_key(key));
    NSArray *others = @[ @"1", @"-", @" ", @",", @"/", @"\u4E2D", @"\u3042", @"\u0627", @"\u05D0", @"\U0001F600", @"\u0301",
                         @"\u20AC" ];
    for (NSString *key in others) ASSERT_TRUE(!is_letter_key(key));
}

static void test_stringunicode_case_insensitive_compare(void) {
    /* equal after the full case folding, as macOS does it */
    ASSERT_EQ([@"\u0424\u0430\u0439\u043B" caseInsensitiveCompare:@"\u0444\u0430\u0439\u043B"], NSOrderedSame);
    ASSERT_EQ([@"\u00E9" caseInsensitiveCompare:@"\u00C9"], NSOrderedSame);
    ASSERT_EQ([@"\u00DF" caseInsensitiveCompare:@"SS"], NSOrderedSame);
    ASSERT_EQ([@"stra\u00DF" "e" caseInsensitiveCompare:@"STRASSE"], NSOrderedSame);
    ASSERT_EQ([@"\u01C6" caseInsensitiveCompare:@"\u01C4"], NSOrderedSame);
    ASSERT_EQ([@"\u01C6" caseInsensitiveCompare:@"\u01C5"], NSOrderedSame);
    ASSERT_EQ([@"\u03A3" caseInsensitiveCompare:@"\u03C2"], NSOrderedSame);
    ASSERT_EQ([@"\u03C3" caseInsensitiveCompare:@"\u03C2"], NSOrderedSame);
    ASSERT_EQ([@"\u212A" caseInsensitiveCompare:@"k"], NSOrderedSame);
    ASSERT_EQ([@"\u00B5" caseInsensitiveCompare:@"\u03BC"], NSOrderedSame);
    ASSERT_EQ([@"\u017F" caseInsensitiveCompare:@"s"], NSOrderedSame);
    ASSERT_EQ([@"\uFB01" caseInsensitiveCompare:@"FI"], NSOrderedSame);
    ASSERT_EQ([@"\u0130" caseInsensitiveCompare:@"i\u0307"], NSOrderedSame);
    ASSERT_EQ([@"\u00C5" caseInsensitiveCompare:@"\u00E5"], NSOrderedSame);
    ASSERT_EQ([@"\uFF21" caseInsensitiveCompare:@"\uFF41"], NSOrderedSame);
    ASSERT_EQ([@"\u00E9" caseInsensitiveCompare:@"e\u0301"], NSOrderedSame); /* canonical equivalents are equal */
    ASSERT_EQ([@"\u00C9" caseInsensitiveCompare:@"e\u0301"], NSOrderedSame);
    /* the order: by the folded text, by code point; accents after the base letter's own decomposition */
    ASSERT_EQ([@"a" caseInsensitiveCompare:@"B"], NSOrderedAscending);
    ASSERT_EQ([@"Z" caseInsensitiveCompare:@"_"], NSOrderedDescending);   /* folded to lowercase: z is above _ */
    ASSERT_EQ([@"`" caseInsensitiveCompare:@"A"], NSOrderedAscending);
    ASSERT_EQ([@"\u00E9" caseInsensitiveCompare:@"e"], NSOrderedDescending);
    ASSERT_EQ([@"\u00E9" caseInsensitiveCompare:@"f"], NSOrderedAscending);
    ASSERT_EQ([@"\u00E4" caseInsensitiveCompare:@"b"], NSOrderedAscending);
    ASSERT_EQ([@"z" caseInsensitiveCompare:@"\u00E4"], NSOrderedDescending);
    ASSERT_EQ([@"\u0416" caseInsensitiveCompare:@"\u0437"], NSOrderedAscending);
    ASSERT_EQ([@"\u042F" caseInsensitiveCompare:@"\u0430"], NSOrderedDescending);
    ASSERT_EQ([@"\u0130" caseInsensitiveCompare:@"i"], NSOrderedDescending);
    ASSERT_EQ([@"ab" caseInsensitiveCompare:@"abc"], NSOrderedAscending);
    ASSERT_EQ([@"" caseInsensitiveCompare:@"a"], NSOrderedAscending);
    ASSERT_EQ([@"" caseInsensitiveCompare:@""], NSOrderedSame);
    /* macOS: the non-localized compare does not fold beyond the BMP (Deseret), the localized one does */
    ASSERT_EQ([@"\U00010428" caseInsensitiveCompare:@"\U00010400"], NSOrderedDescending);
    ASSERT_EQ([@"\U00010428" compare:@"\U00010400" options:NSCaseInsensitiveSearch], NSOrderedDescending);
    ASSERT_EQ([@"\U00010428" localizedCaseInsensitiveCompare:@"\U00010400"], NSOrderedSame);
    ASSERT_EQ([@"a\U00010428" caseInsensitiveCompare:@"A\U00010428"], NSOrderedSame);
    ASSERT_EQ([@"a\U00010428" caseInsensitiveCompare:@"A\U00010400"], NSOrderedDescending);
}

static void test_stringunicode_compare_orders_and_options(void) {
    /* plain compare: by canonical decomposition, as code points: é == e + U+0301, é sorts with e */
    ASSERT_EQ(cmp_of(@"\u00E9", @"e\u0301"), NSOrderedSame);
    ASSERT_EQ(cmp_of(@"\u00E9", @"f"), NSOrderedAscending);
    ASSERT_EQ(cmp_of(@"\u00E9", @"e"), NSOrderedDescending);
    ASSERT_EQ(cmp_of(@"\u0451", @"\u0436"), NSOrderedAscending);
    ASSERT_EQ(cmp_of(@"\u0424\u0430\u0439\u043B", @"\u0444\u0430\u0439\u043B"), NSOrderedAscending);   /* uppercase first by code */
    ASSERT_EQ(cmp_of(@"a", @"B"), NSOrderedDescending);
    ASSERT_EQ(cmp_of(@"A", @"b"), NSOrderedAscending);
    ASSERT_EQ(cmp_of(@"\u00C5", @"A\u030A"), NSOrderedSame);
    /* code point order (not UTF-16 unit order): a supplementary character is after U+FFFF */
    ASSERT_EQ(cmp_of(@"\U00010000", @"\uFFFF"), NSOrderedDescending);
    ASSERT_EQ(cmp_of(@"\U00010400", @"\uFFFF"), NSOrderedDescending);
    ASSERT_EQ(cmp_of(@"\uE000", @"\U00010000"), NSOrderedAscending);
    /* NSLiteralSearch: UTF-16 unit order, no canonical equivalence */
    ASSERT_EQ([@"\U00010000" compare:@"\uFFFF" options:NSLiteralSearch], NSOrderedAscending);
    ASSERT_EQ([@"\uE000" compare:@"\U00010000" options:NSLiteralSearch], NSOrderedDescending);
    ASSERT_EQ([@"\u00E9" compare:@"e\u0301" options:NSLiteralSearch], NSOrderedDescending);
    ASSERT_EQ([@"\u00C9" compare:@"e\u0301" options:NSLiteralSearch | NSCaseInsensitiveSearch], NSOrderedDescending);
    ASSERT_EQ([@"\u00DF" compare:@"SS" options:NSLiteralSearch | NSCaseInsensitiveSearch], NSOrderedSame);
    ASSERT_EQ([@"\u00E9" compare:@"\u00E9" options:NSLiteralSearch], NSOrderedSame);
    /* NSNumericSearch: the digits by value (ASCII digits) */
    ASSERT_EQ([@"a2" compare:@"a10" options:NSNumericSearch], NSOrderedAscending);
    ASSERT_EQ([@"a10" compare:@"a2" options:NSNumericSearch], NSOrderedDescending);
    ASSERT_EQ([@"a2" compare:@"a10"], NSOrderedDescending);
    ASSERT_EQ([@"a02" compare:@"a2" options:NSNumericSearch], NSOrderedSame);
    ASSERT_EQ([@"010" compare:@"10" options:NSNumericSearch], NSOrderedSame);
    ASSERT_EQ([@"a1b" compare:@"a01b" options:NSNumericSearch], NSOrderedSame);
    ASSERT_EQ([@"1.5" compare:@"1.10" options:NSNumericSearch], NSOrderedAscending);
    ASSERT_EQ([@"Layout 2" compare:@"layout 10" options:NSNumericSearch | NSCaseInsensitiveSearch], NSOrderedAscending);
    ASSERT_EQ([@"Layout 2" compare:@"layout 10" options:NSNumericSearch], NSOrderedAscending);
    ASSERT_EQ([@"\u0444\u0430\u0439\u043B" "2" compare:@"\u0424\u0410\u0419\u041B" "10" options:NSNumericSearch | NSCaseInsensitiveSearch], NSOrderedAscending);
    /* NSDiacriticInsensitiveSearch: the marks do not count */
    ASSERT_EQ([@"\u00E9" compare:@"e" options:NSDiacriticInsensitiveSearch], NSOrderedSame);
    ASSERT_EQ([@"\u00E9" compare:@"E" options:NSDiacriticInsensitiveSearch], NSOrderedDescending);
    ASSERT_EQ([@"\u00E9" compare:@"E" options:NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch], NSOrderedSame);
    ASSERT_EQ([@"\u00E4" compare:@"a" options:NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch], NSOrderedSame);
    ASSERT_EQ([@"\u0451" compare:@"\u0435" options:NSDiacriticInsensitiveSearch], NSOrderedSame);
    ASSERT_EQ([@"\u00E9" compare:@"f" options:NSDiacriticInsensitiveSearch], NSOrderedAscending);
    ASSERT_EQ([@"\u00F8" compare:@"o" options:NSDiacriticInsensitiveSearch], NSOrderedDescending); /* no decomposition */
    /* ASCII only strings take the same results as always */
    ASSERT_EQ([@"apple" compare:@"banana"], NSOrderedAscending);
    ASSERT_EQ([@"apple" compare:@"Apple"], NSOrderedDescending);
    ASSERT_EQ([@"apple" caseInsensitiveCompare:@"APPLE"], NSOrderedSame);
    ASSERT_EQ([@"apple" compare:@"apple" options:0], NSOrderedSame);
    /* the other string operations are unchanged */
    ASSERT_TRUE(![@"\u00E9" isEqualToString:@"e\u0301"]);
    ASSERT_TRUE([@"\u0444\u0430\u0439\u043B" hasPrefix:@"\u0444\u0430"]);
    ASSERT_TRUE([@"\u0444\u0430\u0439\u043B" hasSuffix:@"\u0439\u043B"]);
    ASSERT_TRUE(![@"\u0444\u0430\u0439\u043B" isEqualToString:@"\u0424\u0430\u0439\u043B"]);
}

static NSComparisonResult lcmp(NSString *a, NSString *b) { return [a localizedCompare:b]; }
static NSComparisonResult lci(NSString *a, NSString *b) { return [a localizedCaseInsensitiveCompare:b]; }
static NSComparisonResult lstd(NSString *a, NSString *b) { return [a localizedStandardCompare:b]; }

static void test_stringunicode_localized_compares(void) {
    /* case: lowercase first, unless ignored */
    ASSERT_EQ(lcmp(@"a", @"A"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"A", @"a"), NSOrderedDescending);
    ASSERT_EQ(lci(@"A", @"a"), NSOrderedSame);
    ASSERT_EQ(lstd(@"A", @"a"), NSOrderedDescending);
    ASSERT_EQ(lcmp(@"a", @"B"), NSOrderedAscending);          /* letters first, case second (the code order has B first) */
    ASSERT_EQ(lcmp(@"abc", @"ABD"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"Abc", @"aBc"), NSOrderedDescending);
    ASSERT_EQ(lcmp(@"\u0444\u0430\u0439\u043B", @"\u0424\u0430\u0439\u043B"), NSOrderedAscending);
    ASSERT_EQ(lci(@"\u0424\u0430\u0439\u043B", @"\u0444\u0430\u0439\u043B"), NSOrderedSame);
    ASSERT_EQ(lci(@"\u0416", @"\u0436"), NSOrderedSame);
    ASSERT_EQ(lci(@"\u0416", @"\u0437"), NSOrderedAscending);
    ASSERT_EQ(lci(@"\u042F", @"\u0430"), NSOrderedDescending);   /* all of Cyrillic after the Latin */
    ASSERT_EQ(lci(@"z", @"\u0430"), NSOrderedAscending);
    /* accents: after the base letters (é sorts with e), before case */
    ASSERT_EQ(lcmp(@"\u00E9", @"e"), NSOrderedDescending);
    ASSERT_EQ(lcmp(@"\u00E9", @"f"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"e", @"\u00E9"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"\u00E4", @"b"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"z", @"\u00E4"), NSOrderedDescending);
    ASSERT_EQ(lcmp(@"\u00E9" "a", @"eb"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"eb", @"\u00E9" "a"), NSOrderedDescending);
    ASSERT_EQ(lcmp(@"\u00E9", @"\u00C9"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"\u00E9", @"E"), NSOrderedDescending);
    ASSERT_EQ(lcmp(@"\u00E9", @"e\u0301"), NSOrderedSame);       /* canonically equivalent */
    ASSERT_EQ(lcmp(@"\u0451", @"\u0435"), NSOrderedDescending);
    ASSERT_EQ(lcmp(@"\u0451", @"\u0436"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"\u00F8", @"o"), NSOrderedDescending);
    ASSERT_EQ(lcmp(@"\u00F8", @"p"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"\u00E6", @"ae"), NSOrderedDescending);
    ASSERT_EQ(lcmp(@"\u00E6", @"af"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"\u0142", @"l"), NSOrderedDescending);
    ASSERT_EQ(lcmp(@"\u0142", @"m"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"\u00DF", @"ss"), NSOrderedDescending);
    ASSERT_EQ(lci(@"\u00DF", @"ss"), NSOrderedSame);
    ASSERT_EQ(lcmp(@"\u00DF", @"t"), NSOrderedAscending);
    /* punctuation and white space before digits before letters; white space, then '_', '-', ',' ... */
    ASSERT_EQ(lcmp(@"_", @"a"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"Z", @"_"), NSOrderedDescending);
    ASSERT_EQ(lcmp(@"!", @"a"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"#", @"1"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"1", @"a"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"a b", @"ab"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"a-b", @"ab"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"a b", @"a-b"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"a.b", @"a-b"), NSOrderedDescending);
    ASSERT_EQ(lcmp(@"$", @"%"), NSOrderedDescending);
    ASSERT_EQ(lcmp(@"+", @"-"), NSOrderedDescending);
    ASSERT_EQ(lcmp(@"-1", @"1"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"a", @"a "), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"", @"a"), NSOrderedAscending);
    ASSERT_EQ(lcmp(@"", @""), NSOrderedSame);
    /* numbers: by digit only for the standard compare */
    ASSERT_EQ(lcmp(@"a2", @"a10"), NSOrderedDescending);
    ASSERT_EQ(lci(@"a2", @"a10"), NSOrderedDescending);
    ASSERT_EQ(lstd(@"a2", @"a10"), NSOrderedAscending);
    ASSERT_EQ(lstd(@"a10", @"a2"), NSOrderedDescending);
    ASSERT_EQ(lstd(@"Layout 2", @"Layout 10"), NSOrderedAscending);
    ASSERT_EQ(lstd(@"Layout 10", @"Layout 2"), NSOrderedDescending);
    ASSERT_EQ(lstd(@"x9", @"x10"), NSOrderedAscending);
    ASSERT_EQ(lstd(@"1.5", @"1.10"), NSOrderedAscending);
    ASSERT_EQ(lstd(@"file1.mp3", @"file10.mp3"), NSOrderedAscending);
    ASSERT_EQ(lstd(@"file1.mp3", @"File2.mp3"), NSOrderedAscending);
    ASSERT_EQ(lstd(@"a02", @"a2"), NSOrderedDescending);          /* the same value: more zeros last */
    ASSERT_EQ(lstd(@"007", @"7"), NSOrderedDescending);
    ASSERT_EQ(lstd(@"10", @"9"), NSOrderedDescending);
    ASSERT_EQ(lstd(@"\u0424\u0430\u0439\u043B" "2.mp3", @"\u0444\u0430\u0439\u043B" "10.mp3"), NSOrderedAscending);
    ASSERT_EQ(lstd(@"\u0444\u0430\u0439\u043B" "10.mp3", @"\u0424\u0430\u0439\u043B" "1.mp3"), NSOrderedDescending);
    ASSERT_EQ(lstd(@"a1b", @"a01b"), NSOrderedAscending);
    /* the ligatures and the digraphs equal their letters except for the standard compare */
    ASSERT_EQ(lcmp(@"\uFB01", @"fi"), NSOrderedSame);
    ASSERT_EQ(lstd(@"\uFB01", @"fi"), NSOrderedDescending);
    ASSERT_EQ(lcmp(@"\u01C6", @"d\u017E"), NSOrderedSame);
    /* a non breaking space is a space */
    ASSERT_EQ(lcmp(@"a\u00A0" "b", @"a b"), NSOrderedSame);
    ASSERT_EQ(lstd(@"a\u00A0" "b", @"a b"), NSOrderedDescending);
}

/* Applications sort opened file names with localizedCaseInsensitiveCompare: and names of items with
   localizedStandardCompare:; the results are those printed by sortedArrayUsingSelector: on macOS */
static void test_stringunicode_sorting_of_file_and_item_names(void) {
    /* (a universal character name takes exactly four hex digits, so the digit after it is a digit) */
    NSArray *names = @[ @"\u0424\u0430\u0439\u043B2.mp3", @"\u0444\u0430\u0439\u043B10.mp3", @"\u0424\u0430\u0439\u043B1.mp3" ];
    NSArray *sorted = [names sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    ASSERT_TRUE(EQ([sorted componentsJoinedByString:@","],
                   @"\u0424\u0430\u0439\u043B" "1.mp3,\u0444\u0430\u0439\u043B" "10.mp3,\u0424\u0430\u0439\u043B" "2.mp3"));
    sorted = [names sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    ASSERT_TRUE(EQ([sorted componentsJoinedByString:@","],
                   @"\u0424\u0430\u0439\u043B" "1.mp3,\u0424\u0430\u0439\u043B" "2.mp3,\u0444\u0430\u0439\u043B" "10.mp3"));
    sorted = [names sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)];
    ASSERT_TRUE(EQ([sorted componentsJoinedByString:@","],
                   @"\u0424\u0430\u0439\u043B" "1.mp3,\u0444\u0430\u0439\u043B" "10.mp3,\u0424\u0430\u0439\u043B" "2.mp3"));
    sorted = [names sortedArrayUsingSelector:@selector(compare:)];
    ASSERT_TRUE(EQ([sorted componentsJoinedByString:@","],
                   @"\u0424\u0430\u0439\u043B" "1.mp3,\u0424\u0430\u0439\u043B" "2.mp3,\u0444\u0430\u0439\u043B" "10.mp3"));
    NSArray *layouts = @[ @"Layout 10", @"Layout 2", @"layout 1", @"Default", @"\u00C9cran 3", @"Ecran 20", @"Ecran 4" ];
    sorted = [layouts sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    ASSERT_TRUE(EQ([sorted componentsJoinedByString:@","], @"Default,\u00C9cran 3,Ecran 4,Ecran 20,layout 1,Layout 2,Layout 10"));
}

static BOOL range_is(NSRange r, NSUInteger loc, NSUInteger len) {
    return r.location == loc && r.length == len;
}

static BOOL not_found(NSRange r) {
    return r.location == NSNotFound;
}

static void test_stringunicode_contains_string(void) {
    ASSERT_TRUE([@"Hello World" containsString:@"o W"]);
    ASSERT_TRUE(![@"Hello World" containsString:@"world"]);
    ASSERT_TRUE(![@"Hello" containsString:@"Hello World"]);
    ASSERT_TRUE(![@"Hello" containsString:@""] && ![@"" containsString:@""]);
    ASSERT_TRUE([@"caf\u00e9" containsString:@"e\u0301"]);
}

static void test_stringunicode_range_of_string_options(void) {
    NSString *hello = @"Hello World";
    ASSERT_TRUE(not_found([hello rangeOfString:@"world"]));
    ASSERT_TRUE(range_is([hello rangeOfString:@"world" options:NSCaseInsensitiveSearch], 6, 5));
    ASSERT_TRUE(range_is([hello rangeOfString:@"o" options:NSBackwardsSearch], 7, 1));
    ASSERT_TRUE(range_is([hello rangeOfString:@"o" options:NSBackwardsSearch | NSCaseInsensitiveSearch], 7, 1));
    ASSERT_TRUE(range_is([hello rangeOfString:@"hello" options:NSAnchoredSearch | NSCaseInsensitiveSearch], 0, 5));
    ASSERT_TRUE(not_found([hello rangeOfString:@"world" options:NSAnchoredSearch | NSCaseInsensitiveSearch]));
    ASSERT_TRUE(range_is([hello rangeOfString:@"world" options:NSAnchoredSearch | NSBackwardsSearch | NSCaseInsensitiveSearch], 6, 5));
    ASSERT_TRUE(not_found([hello rangeOfString:@"" options:0]));
    ASSERT_TRUE(not_found([hello rangeOfString:@"" options:NSCaseInsensitiveSearch]));
    ASSERT_TRUE(range_is([hello rangeOfString:@"o W" options:NSLiteralSearch], 4, 3));
    /* Cyrillic */
    NSString *privet = @"\u041F\u0440\u0438\u0432\u0435\u0442 \u041C\u0438\u0440";
    ASSERT_TRUE(range_is([privet rangeOfString:@"\u043C\u0438\u0440" options:NSCaseInsensitiveSearch], 7, 3));
    ASSERT_TRUE(not_found([privet rangeOfString:@"\u043C\u0438\u0440"]));
    ASSERT_TRUE(range_is([privet rangeOfString:@"\u041F\u0420\u0418" options:NSCaseInsensitiveSearch | NSAnchoredSearch], 0, 3));
    /* the full case folding: ß is ss */
    ASSERT_TRUE(range_is([@"stra\u00DF" "e" rangeOfString:@"SS" options:NSCaseInsensitiveSearch], 4, 1));
    ASSERT_TRUE(range_is([@"STRASSE" rangeOfString:@"\u00DF" options:NSCaseInsensitiveSearch], 4, 2));
    ASSERT_TRUE(range_is([@"STRASSE" rangeOfString:@"stra\u00DF" "e" options:NSCaseInsensitiveSearch], 0, 7));
    ASSERT_TRUE(not_found([@"strasse" rangeOfString:@"\u00DF"]));
    ASSERT_TRUE(not_found([@"x\u00DF" "y" rangeOfString:@"s" options:NSCaseInsensitiveSearch]));   /* inside a character */
    ASSERT_TRUE(range_is([@"x\u00DF" "y" rangeOfString:@"ss" options:NSCaseInsensitiveSearch], 1, 1));
    ASSERT_TRUE(range_is([@"xSSy" rangeOfString:@"\u00DF" options:NSCaseInsensitiveSearch], 1, 2));
    ASSERT_TRUE(not_found([@"xSy" rangeOfString:@"\u00DF" options:NSCaseInsensitiveSearch]));
    ASSERT_TRUE(range_is([@"\u01C6" rangeOfString:@"\u01C4" options:NSCaseInsensitiveSearch], 0, 1));
    ASSERT_TRUE(range_is([@"\uFB01ne" rangeOfString:@"fi" options:NSCaseInsensitiveSearch], 0, 1));
    ASSERT_TRUE(range_is([@"fine" rangeOfString:@"\uFB01" options:NSCaseInsensitiveSearch], 0, 2));
    ASSERT_TRUE(not_found([@"\uFB01ne" rangeOfString:@"fi"]));
    ASSERT_TRUE(range_is([@"\u0391\u03A3" rangeOfString:@"\u03B1\u03C2" options:NSCaseInsensitiveSearch], 0, 2));
    ASSERT_TRUE(range_is([@"\u0391\u03A3" rangeOfString:@"\u03B1\u03C3" options:NSCaseInsensitiveSearch], 0, 2));
    /* canonical equivalence unless literal; a match never ends inside a composed character sequence */
    ASSERT_TRUE(not_found([@"caf\u00E9" rangeOfString:@"e"]));
    ASSERT_TRUE(not_found([@"cafe\u0301" rangeOfString:@"e"]));
    ASSERT_TRUE(range_is([@"caf\u00E9" rangeOfString:@"e" options:NSDiacriticInsensitiveSearch], 3, 1));
    ASSERT_TRUE(range_is([@"cafe\u0301" rangeOfString:@"\u00E9"], 3, 2));
    ASSERT_TRUE(range_is([@"caf\u00E9" rangeOfString:@"e\u0301"], 3, 1));
    ASSERT_TRUE(range_is([@"caf\u00E9" rangeOfString:@"\u00E9" options:NSLiteralSearch], 3, 1));
    ASSERT_TRUE(not_found([@"cafe\u0301" rangeOfString:@"\u00E9" options:NSLiteralSearch]));
    ASSERT_TRUE(range_is([@"caf\u00E9" rangeOfString:@"E" options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch], 3, 1));
    ASSERT_TRUE(range_is([@"caf\u00E9" rangeOfString:@"\u00C9" options:NSCaseInsensitiveSearch], 3, 1));
    ASSERT_TRUE(range_is([@"CAF\u00C9" rangeOfString:@"\u00E9" options:NSCaseInsensitiveSearch], 3, 1));
    ASSERT_TRUE(range_is([@"cafe\u0301 x" rangeOfString:@"x"], 6, 1));
    ASSERT_TRUE(not_found([@"\u0130stanbul" rangeOfString:@"i" options:NSCaseInsensitiveSearch]));
    ASSERT_TRUE(range_is([@"\u0130stanbul" rangeOfString:@"i\u0307" options:NSCaseInsensitiveSearch], 0, 1));
    /* the ranges are in UTF-16 units: a supplementary character is 2 */
    ASSERT_TRUE(range_is([@"x\U00010428y" rangeOfString:@"y"], 3, 1));
    ASSERT_TRUE(range_is([@"x\U00010428y" rangeOfString:@"\U00010428"], 1, 2));
    ASSERT_TRUE(range_is([@"x\U00010428y" rangeOfString:@"y" options:NSBackwardsSearch], 3, 1));
    ASSERT_TRUE(range_is([@"\U0001F600 \u0444\u0430\u0439\u043B" rangeOfString:@"\u0424\u0410" options:NSCaseInsensitiveSearch], 3, 2));
    ASSERT_TRUE(not_found([@"x\U00010428y" rangeOfString:@"\U00010400" options:NSCaseInsensitiveSearch]));   /* macOS: not folded */
    ASSERT_TRUE(not_found([@"x" rangeOfString:@"xy"]));
    /* the plain search is as it was */
    ASSERT_TRUE(range_is([@"hello world" rangeOfString:@"o w"], 4, 3));
    ASSERT_TRUE(range_is([@"a\U0001F600b\u00E9" rangeOfString:@"b\u00E9"], 3, 2));
}

static void test_stringunicode_long_strings_and_sorting_speed(void) {
    /* 4000 names sorted with the localized selectors, and compared with every option, in well under a second or two */
    NSMutableArray *names = [NSMutableArray array];
    for (int i = 0; i < 4000; i++) {
        [names addObject:[NSString stringWithFormat:@"\u0422\u0440\u0435\u043A %d \u2013 Caf\u00E9 %d.mp3", (i * 7919) % 4000, i % 17]];
    }
    NSArray *sorted = [names sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    ASSERT_EQ(sorted.count, 4000);
    for (NSUInteger i = 1; i < sorted.count; i++) {
        ASSERT_TRUE([sorted[i - 1] localizedStandardCompare:sorted[i]] != NSOrderedDescending);
    }
    NSMutableString *big = [NSMutableString string];
    for (int i = 0; i < 20000; i++) [big appendString:@"\u0444\u0430\u0439\u043B "];
    NSString *other = [big stringByAppendingString:@"\u0416"];
    ASSERT_EQ([big caseInsensitiveCompare:other], NSOrderedAscending);
    ASSERT_EQ([[big uppercaseString] length], big.length);
    ASSERT_TRUE(range_is([other rangeOfString:@"\u0436" options:NSCaseInsensitiveSearch | NSBackwardsSearch], big.length, 1));
}

void run_stringunicode_tests(void) {
    RUN_TEST(test_stringunicode_case_methods);
    RUN_TEST(test_stringunicode_uppercase_of_field_values);
    RUN_TEST(test_stringunicode_key_letter_detection);
    RUN_TEST(test_stringunicode_case_insensitive_compare);
    RUN_TEST(test_stringunicode_compare_orders_and_options);
    RUN_TEST(test_stringunicode_localized_compares);
    RUN_TEST(test_stringunicode_sorting_of_file_and_item_names);
    RUN_TEST(test_stringunicode_contains_string);
    RUN_TEST(test_stringunicode_range_of_string_options);
    RUN_TEST(test_stringunicode_long_strings_and_sorting_speed);
}
