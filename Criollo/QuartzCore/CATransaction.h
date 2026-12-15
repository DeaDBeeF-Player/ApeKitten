#ifndef CRIOLLO_QUARTZCORE_CATRANSACTION_H
#define CRIOLLO_QUARTZCORE_CATRANSACTION_H

#import <Foundation/Foundation.h>

@interface CATransaction : NSObject

+ (void)begin;
+ (void)commit;
+ (void)flush;
+ (BOOL)disableActions;
+ (void)setDisableActions:(BOOL)flag;
+ (CFTimeInterval)animationDuration;
+ (void)setAnimationDuration:(CFTimeInterval)dur;

@end

#endif /* CRIOLLO_QUARTZCORE_CATRANSACTION_H */
