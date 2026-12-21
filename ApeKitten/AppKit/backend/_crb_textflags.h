/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _crb_textflags.h: what a program asked of the smoothing of text in a graphics state (CGContextSetShouldAntialias,
 * CGContextSetAllowsAntialiasing, CGContextSetShouldSmoothFonts, CGContextSetAllowsFontSmoothing). No flag: the text is
 * smoothed as the system's setting says. Plain C, for the C++ files of the backends as well.
 */
#ifndef APEKITTEN_CRB_TEXTFLAGS_H
#define APEKITTEN_CRB_TEXTFLAGS_H

enum {
    CRContextTextNoAntialias = 1,          /* no smoothing at all: the edges of the glyphs are on or off */
    CRContextTextNoSmoothing = 2,          /* no LCD (colour fringes): grey smoothing at most */
    CRContextTextAntialiasDisallowed = 4,  /* the same, as "allows" (both must be true, as in Core Graphics) */
    CRContextTextSmoothingDisallowed = 8
};

#endif /* APEKITTEN_CRB_TEXTFLAGS_H */
