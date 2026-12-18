/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSERROR_H
#define APEKITTEN_FOUNDATION_NSERROR_H

#import <Foundation/NSObject.h>
#import <Foundation/NSString.h>

NS_ASSUME_NONNULL_BEGIN

typedef NSString *NSErrorDomain;
extern NSString *const NSLocalizedDescriptionKey;

@interface NSError : NSObject

@property (readonly, copy) NSString *domain;
@property (readonly) NSInteger code;
@property (readonly, copy) NSString *localizedDescription;

+ (instancetype)errorWithDomain:(NSString *)domain code:(NSInteger)code userInfo:(nullable id)dict NS_SWIFT_UNAVAILABLE("");

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSERROR_H */
