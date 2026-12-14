#import <Foundation/NSObject.h>

@class NSCharacterSet;

@interface NSString : NSObject

+ (instancetype)stringWithUTF8String:(const char *)nullTerminatedCString;
- (instancetype)initWithUTF8String:(const char *)nullTerminatedCString;

@property (readonly) const char *UTF8String;
@property (readonly) NSUInteger length;

- (NSString *)stringByTrimmingCharactersInSet:(NSCharacterSet *)set;

@end
