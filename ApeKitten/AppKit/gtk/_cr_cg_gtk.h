/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* What the files which paint with cairo themselves need to know of the graphics state of CRCoreGraphics.m */
#ifndef APEKITTEN_CR_CG_GTK_H
#define APEKITTEN_CR_CG_GTK_H

#import <CoreGraphics/CoreGraphics.h>

/* The transform of the graphics state cannot be inverted: nothing may be painted. The matrix of the cairo context is
   still the one before that transform. */
extern int _cr_cg_singular(CGContextRef c);

#endif /* APEKITTEN_CR_CG_GTK_H */
