/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRMenuAccessKeys.h: the letters which open or perform the items of a menu or a menu bar after Alt. NSMenuItem has none,
 * so they are chosen from the titles. No drawing and no toolkit here.
 */
#ifndef APEKITTEN_CRMENUACCESSKEYS_H
#define APEKITTEN_CRMENUACCESSKEYS_H

#import <Foundation/Foundation.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN

/* The access key of each title: one character in upper case, @"" for none. No two titles have the same one, whatever the
   case. The same titles always give the same keys.
   In the order of the titles each one gets the first of these which is still free:
     1. the first letter or digit of the title
     2. the first one of another word
     3. any other one
   Letters of another script than that of the first letter come after all of these (they need another keyboard layout).
   Chinese, Japanese and Korean characters are never a key, since no single key types them. A letter with combining marks
   is one character: the precomposed one if there is one, else the letter alone.
   positions (one per title, may be NULL): where the character is in the title, in UTF-16 units; NSNotFound for none. */
extern NSArray<NSString *> *_CRMenuAccessKeysForTitles(NSArray<NSString *> *titles, NSUInteger *_Nullable positions);

/* The index of the title whose key is this character (a code point), in upper or lower case; -1 if there is none */
extern NSInteger _CRMenuAccessKeyIndex(NSArray<NSString *> *_Nullable keys, uint32_t character);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRMENUACCESSKEYS_H */
