/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CREyedropper.h: the picture of the eyedropper for the backends which show it themselves (backend/_crb_panel.h): what
 * was on the screens when it was started, with a round magnifier over the place of the pointer and the value of its
 * colour next to it. The backend takes the pixels, shows the picture in a window over all screens and moves the lens.
 */
#ifndef APEKITTEN_CREYEDROPPER_H
#define APEKITTEN_CREYEDROPPER_H

#import <Foundation/Foundation.h>
#import "_CRColorModel.h"
#include <stdint.h>

/* The cells of the magnifier in each direction (an odd number: the one in the middle is that of the pointer) */
#define _CREyedropperCells 11

@interface _CREyedropperPicture : NSObject
/* Takes over the pixels (from malloc): 32 bits each, 0x..RRGGBB, the rows from the top without a gap */
- (instancetype)initWithPixels:(uint32_t *)pixels width:(int)width height:(int)height;
@property (nonatomic, readonly) int width, height;
/* The picture to show, as the pixels above */
@property (nonatomic, readonly) const uint32_t *pixels;
/* Moves the lens to a pixel. scale: the pixels in a point there; screen: the screen of that place, in pixels, for the
   value to be in it. Returns the rectangle of the picture which has changed (integral, in the picture). */
- (NSRect)moveLensToX:(int)x y:(int)y scale:(double)scale screen:(NSRect)screen;
/* What was on the screen there (the nearest pixel, if it is outside) */
- (_CRColorRGB)colorAtX:(int)x y:(int)y;
@end

#endif /* APEKITTEN_CREYEDROPPER_H */
