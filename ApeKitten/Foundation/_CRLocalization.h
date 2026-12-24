/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The texts which ApeKitten itself shows ("Search", "Hide Toolbar", the titles of the file dialogs), in the language
 * which the program has chosen with +[NSBundle crUseLanguage:]. They are English before that.
 *
 *     menuItem.title = _CRLocalized(@"Hide Toolbar");
 *     [NSString stringWithFormat:_CRLocalized(@"Version %@"), version];
 *
 * The translations are in po/ and are compiled into the library. After a change of a text run scripts/update-po.sh.
 */
#ifndef _CR_LOCALIZATION_H
#define _CR_LOCALIZATION_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/* The translation of an English text, or the text itself when there is none. The compiler checks the arguments of a
   translated format string as those of the English one. */
#ifdef __cplusplus
extern "C"
#else
extern
#endif
NSString *_CRLocalized(NSString *text) __attribute__((format_arg(1)));

NS_ASSUME_NONNULL_END

#endif
