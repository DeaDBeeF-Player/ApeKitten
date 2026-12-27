/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_QUARTZCORE_CAANIMATION_H
#define APEKITTEN_QUARTZCORE_CAANIMATION_H

#import <Foundation/Foundation.h>
#import <QuartzCore/CAMediaTimingFunction.h>

NS_ASSUME_NONNULL_BEGIN

/* APEKITTEN STUB: the animations describe how the animator of a view or a window changes a property (-animationForKey:).
   They cannot be added to a layer, and there are no groups, key frames, springs and transitions. */
@interface CAAnimation : NSObject <NSCopying>
+ (instancetype)animation;
/* Seconds. 0: that of the animation context. */
@property CFTimeInterval duration;
/* For an animation context which has none. nil: an even pace. */
@property (nullable, strong) CAMediaTimingFunction *timingFunction;
@end

@interface CAPropertyAnimation : CAAnimation
+ (instancetype)animationWithKeyPath:(nullable NSString *)path;
@property (nullable, copy) NSString *keyPath;
@end

/* From one value to another: an NSNumber, or an NSValue with a point, a size or a rectangle */
@interface CABasicAnimation : CAPropertyAnimation
/* nil: from the value which the property has when the animation begins */
@property (nullable, strong) id fromValue;
/* APEKITTEN STUB: an animator goes to the value which is set through it, whatever this is */
@property (nullable, strong) id toValue;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_QUARTZCORE_CAANIMATION_H */
