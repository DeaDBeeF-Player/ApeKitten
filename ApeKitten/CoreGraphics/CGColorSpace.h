/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* There are only RGB colour spaces (device RGB and sRGB, which are the same here) */

#ifndef APEKITTEN_COREGRAPHICS_CGCOLORSPACE_H
#define APEKITTEN_COREGRAPHICS_CGCOLORSPACE_H

#import <CoreGraphics/CGBase.h>

typedef struct CGColorSpace *CGColorSpaceRef;

CF_IMPLICIT_BRIDGING_ENABLED
CF_ASSUME_NONNULL_BEGIN

CG_EXTERN const CFStringRef kCGColorSpaceSRGB;

CG_EXTERN CGColorSpaceRef cg_nullable CGColorSpaceCreateDeviceRGB(void);

/* NULL for every name but kCGColorSpaceSRGB */
CG_EXTERN CGColorSpaceRef _Nullable CGColorSpaceCreateWithName(CFStringRef cg_nullable name);

CG_EXTERN void CGColorSpaceRelease(CGColorSpaceRef cg_nullable CF_RELEASES_ARGUMENT space);

CF_ASSUME_NONNULL_END
CF_IMPLICIT_BRIDGING_DISABLED

#endif /* APEKITTEN_COREGRAPHICS_CGCOLORSPACE_H */
