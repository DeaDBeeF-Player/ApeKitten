#ifndef APEKITTEN_FOUNDATION_NSERROR_H
#define APEKITTEN_FOUNDATION_NSERROR_H

#import <Foundation/NSObject.h>
#import <Foundation/NSString.h>

typedef NSString *NSErrorDomain;
extern NSString *const NSLocalizedDescriptionKey;

@interface NSError : NSObject

@property (readonly, copy) NSString *domain;
@property (readonly) NSInteger code;
@property (readonly, copy) NSString *localizedDescription;

+ (instancetype)errorWithDomain:(NSString *)domain code:(NSInteger)code userInfo:(id)dict;

@end

#endif /* APEKITTEN_FOUNDATION_NSERROR_H */
