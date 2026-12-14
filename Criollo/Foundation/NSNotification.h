#ifndef CRIOLLO_FOUNDATION_NSNOTIFICATION_H
#define CRIOLLO_FOUNDATION_NSNOTIFICATION_H

#import <Foundation/NSObject.h>
#import <Foundation/NSString.h>

@interface NSNotification : NSObject

@property (readonly, copy) NSString *name;
@property (readonly, strong) id object;

+ (instancetype)notificationWithName:(NSString *)aName object:(id)anObject;

@end

#endif /* CRIOLLO_FOUNDATION_NSNOTIFICATION_H */
