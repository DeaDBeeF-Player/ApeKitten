#import <Foundation/NSObject.h>

@interface NSString : NSObject

+ (instancetype)stringWithUTF8String:(const char *)nullTerminatedCString;
- (instancetype)initWithUTF8String:(const char *)nullTerminatedCString;

@property (readonly) const char *UTF8String;
@property (readonly) NSUInteger length;

@end
