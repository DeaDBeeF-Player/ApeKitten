#ifndef CRIOLLO_FOUNDATION_NSURL_H
#define CRIOLLO_FOUNDATION_NSURL_H

#import <Foundation/NSObject.h>
#import <Foundation/NSString.h>

@interface NSURL : NSObject

@property (readonly, copy) NSString *absoluteString;
@property (readonly, copy) NSString *scheme;

+ (instancetype)URLWithString:(NSString *)URLString;
- (instancetype)initWithString:(NSString *)URLString;

@end

#endif /* CRIOLLO_FOUNDATION_NSURL_H */
