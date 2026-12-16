#ifndef APEKITTEN_QUARTZCORE_CATRANSACTION_H
#define APEKITTEN_QUARTZCORE_CATRANSACTION_H

#import <Foundation/Foundation.h>

extern NSString *const kCATransactionDisableActions;

@interface CATransaction : NSObject

+ (void)begin;
+ (void)commit;
+ (void)flush;
+ (BOOL)disableActions;
+ (void)setDisableActions:(BOOL)flag;
+ (CFTimeInterval)animationDuration;
+ (void)setAnimationDuration:(CFTimeInterval)dur;
+ (void)setValue:(id)anObject forKey:(NSString *)key;

@end

#endif /* APEKITTEN_QUARTZCORE_CATRANSACTION_H */
