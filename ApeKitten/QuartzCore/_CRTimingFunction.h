/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* _CRTimingFunction.h: what the code which runs animations asks of a timing curve */
#ifndef APEKITTEN_CRTIMINGFUNCTION_H
#define APEKITTEN_CRTIMINGFUNCTION_H

#import <QuartzCore/CAMediaTimingFunction.h>

@interface CAMediaTimingFunction (CRValue)
/* 0 to 1 for a time from 0 to 1 (more or less than that in between, if the control points say so) */
- (double)_valueAtTime:(double)time;
@end

#endif /* APEKITTEN_CRTIMINGFUNCTION_H */
