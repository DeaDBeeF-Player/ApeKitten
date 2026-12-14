#ifndef CRIOLLO_FOUNDATION_NSERROR_H
#define CRIOLLO_FOUNDATION_NSERROR_H

#import <Foundation/NSObject.h>
#import <Foundation/NSString.h>

@interface NSError : NSObject

@property (readonly, copy) NSString *domain;
@property (readonly) NSInteger code;

+ (instancetype)errorWithDomain:(NSString *)domain code:(NSInteger)code userInfo:(id)dict;

@end

#endif /* CRIOLLO_FOUNDATION_NSERROR_H */
