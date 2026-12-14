#ifndef CRIOLLO_FOUNDATION_NSDATA_H
#define CRIOLLO_FOUNDATION_NSDATA_H

#import <Foundation/NSObject.h>

@interface NSData : NSObject

@property (readonly) const void *bytes;
@property (readonly) NSUInteger length;

+ (instancetype)dataWithBytes:(const void *)bytes length:(NSUInteger)length;
- (instancetype)initWithBytes:(const void *)bytes length:(NSUInteger)length;

@end

#endif /* CRIOLLO_FOUNDATION_NSDATA_H */
