#ifndef CRIOLLO_FOUNDATION_NSCHARACTERSET_H
#define CRIOLLO_FOUNDATION_NSCHARACTERSET_H

#import <Foundation/NSObject.h>

@interface NSCharacterSet : NSObject

+ (NSCharacterSet *)whitespaceCharacterSet;
+ (NSCharacterSet *)whitespaceAndNewlineCharacterSet;
- (BOOL)characterIsMember:(unichar)aCharacter;

@end

#endif /* CRIOLLO_FOUNDATION_NSCHARACTERSET_H */
