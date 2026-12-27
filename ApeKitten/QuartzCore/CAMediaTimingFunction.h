/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_QUARTZCORE_CAMEDIATIMINGFUNCTION_H
#define APEKITTEN_QUARTZCORE_CAMEDIATIMINGFUNCTION_H

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NSString *CAMediaTimingFunctionName;
extern CAMediaTimingFunctionName const kCAMediaTimingFunctionLinear;        /* (0, 0) (1, 1) */
extern CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseIn;        /* (0.42, 0) (1, 1) */
extern CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseOut;       /* (0, 0) (0.58, 1) */
extern CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseInEaseOut; /* (0.42, 0) (0.58, 1) */
extern CAMediaTimingFunctionName const kCAMediaTimingFunctionDefault;       /* (0.25, 0.1) (0.25, 1) */

/* How far an animation is after a part of its time: a cubic Bezier curve from (0, 0) to (1, 1), x is the time */
@interface CAMediaTimingFunction : NSObject
+ (instancetype)functionWithName:(CAMediaTimingFunctionName)name;
+ (instancetype)functionWithControlPoints:(float)c1x :(float)c1y :(float)c2x :(float)c2y;
/* c1x and c2x are kept within 0 to 1 */
- (instancetype)initWithControlPoints:(float)c1x :(float)c1y :(float)c2x :(float)c2y;
/* index: 0 to 3, the first and the last one are the ends of the curve */
- (void)getControlPointAtIndex:(size_t)idx values:(float[_Nonnull 2])ptr;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_QUARTZCORE_CAMEDIATIMINGFUNCTION_H */
