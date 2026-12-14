#import <Foundation/Foundation.h>

@interface NSApplication : NSObject

+ (NSApplication *)sharedApplication;
- (void)terminate:(id)sender;

@end
