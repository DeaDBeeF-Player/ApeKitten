/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRLocalization.m: the language of ApeKitten's own texts. The build defines CR_LOCALIZATION=1 when it compiles
 * tinytext (external/tinytext or a copy of the program's, its src/ in the include path) and the table of the
 * translations (made from po/) into the library. Without it the texts are English.
 */
#import "_CRLocalization.h"

#if CR_LOCALIZATION

#define TINYTEXT_STATIC
#define TINYTEXT_NO_MACROS
#include "tinytext.h"

extern TINYTEXT_API const tinytext_table_t _CRTranslations[];

/* tinytext takes an empty language from the environment; here it is English */
static BOOL g_translated;

NSString *_CRLocalized(NSString *text) {
    if (!g_translated) return text;
    const char *original = text.UTF8String;
    const char *translated = tinytext_get(NULL, original);
    return translated == original ? text : @(translated);
}

@implementation NSBundle (CRLocalization)

+ (BOOL)crUseLanguage:(NSString *)language {
    g_translated = language.length > 0 && tinytext_init_table(_CRTranslations, language.UTF8String) == 0;
    return g_translated;
}

@end

#else

NSString *_CRLocalized(NSString *text) {
    return text;
}

@implementation NSBundle (CRLocalization)

+ (BOOL)crUseLanguage:(NSString *)language {
    (void)language;
    return NO;
}

@end

#endif
