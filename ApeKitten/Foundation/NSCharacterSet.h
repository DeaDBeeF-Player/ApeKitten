/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSCHARACTERSET_H
#define APEKITTEN_FOUNDATION_NSCHARACTERSET_H

#import <Foundation/NSObject.h>

NS_ASSUME_NONNULL_BEGIN

@interface NSCharacterSet : NSObject

+ (NSCharacterSet *)whitespaceCharacterSet;
+ (NSCharacterSet *)whitespaceAndNewlineCharacterSet;
- (BOOL)characterIsMember:(unichar)aCharacter;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSCHARACTERSET_H */
