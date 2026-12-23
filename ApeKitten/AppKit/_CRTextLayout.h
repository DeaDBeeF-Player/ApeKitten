/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * _CRTextLayout: the layout of an attributed string into lines of runs, the same code on every backend. It only uses
 * the primitives of backend/_crb_text.h (font metrics, the width of a single line run, drawing of a run at a baseline).
 *
 * Input: an NSAttributedString (the font, foreground colour, underline, strikethrough, background colour, baseline
 * offset and kern attributes of its runs; the paragraph style of the first character of each paragraph: alignment,
 * line break mode, line spacing, paragraph spacing, indents, line height multiple, minimum and maximum line height), a
 * width (<= 0: unbounded, nothing is wrapped or truncated), a line break mode and a maximum number of lines.
 *
 * Output: lines of runs with widths and baselines, the size of the whole, and a function which draws it.
 *
 * - All ranges are UTF-16 ranges of the string of the attributed string. Lines break at the boundaries of composed
 *   character sequences only (a surrogate pair, a base character with its combining marks, an emoji with its
 *   modifiers, variation selectors and zero width joiners, a pair of regional indicators): never inside an emoji.
 * - Word wrapping breaks after spaces (the spaces at the end of a wrapped line are not part of it), after a hyphen
 *   between two letters or digits, and between ideographs; a word wider than the line is broken between characters.
 *   Character wrapping breaks anywhere. A paragraph (the text up to a \n, \r, \r\n, U+2028 or U+2029 terminator) always
 *   starts a new line. An empty string makes one empty line.
 * - Clipping: a line is not shortened (it is clipped to the width when drawn). Truncating tail, head and middle: one
 *   line per paragraph, with U+2026 in the font of the last visible run (of the first one that is visible for head)
 *   where the text was cut. With a maximum number of lines the last line is truncated at the tail when text follows.
 * - Widths of runs are measured by the backend one run at a time and add up: the kerning between the last glyph of a run
 *   and the first one of the next is not applied (the font is another one, or the colour at least). The kern attribute
 *   adds its value after every character of its run (and takes the pair kerning of that run away).
 * - Alignment: left, right and center within the width (or, unbounded, within the widest line); natural is left aligned.
 *   Justified lines have the spaces between their words widened, all but the last line of a paragraph, which is left
 *   aligned like a line without a space. There is no right to left text.
 */
#ifndef APEKITTEN_CRTEXTLAYOUT_H
#define APEKITTEN_CRTEXTLAYOUT_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

/* lineBreakMode: use the one of the paragraph style of each paragraph (word wrapping if it has none) */
extern const NSUInteger _CRTextLayoutParagraphLineBreakMode;

/* A piece of a line in one font and colour. Positions are relative to the line */
@interface _CRTextLayoutRun : NSObject
/* The UTF-16 range of the string which the run shows; {NSNotFound, 0} for the ellipsis of a truncated line */
@property (readonly) NSRange range;
@property (readonly) BOOL isEllipsis;
@property (readonly, copy) NSString *text;
@property (readonly, copy) NSString *fontFamily;
@property (readonly) CGFloat fontSize;
@property (readonly) BOOL bold;
/* The font is italic, or the run is slanted by NSObliquenessAttributeName */
@property (readonly) BOOL italic;
/* The traits of the font (CRFontTraits of backend/_crb_text.h) */
@property (readonly) NSUInteger fontTraits;
@property (readonly) CGFloat x;
@property (readonly) CGFloat width;
@end

@interface _CRTextLayoutLine : NSObject
/* The UTF-16 range of the text of the line, the spaces at the end of a wrapped line and the terminator excluded; for
   a truncated line the whole range which was cut */
@property (readonly) NSRange range;
@property (readonly) BOOL truncated;
@property (readonly, copy) NSArray<_CRTextLayoutRun *> *runs;
/* From the left edge of the layout to the left edge of the first run, and the width of the runs */
@property (readonly) CGFloat x;
@property (readonly) CGFloat width;
/* From the top of the layout to the top of the line, of its line box, and to its baseline */
@property (readonly) CGFloat top;
@property (readonly) CGFloat height;
@property (readonly) CGFloat baseline;
@end

@interface _CRTextLayout : NSObject

- (instancetype)initWithAttributedString:(NSAttributedString *)string
                                   width:(CGFloat)width
                           lineBreakMode:(NSUInteger)lineBreakMode
                                maxLines:(NSUInteger)maxLines;
/* The text of a text layer. Every paragraph is a line of its own, or several when it is wrapped at word boundaries: as many
   as go into the height as a whole, but at least one. What is too wide for a line, and what is left of a paragraph for its
   last line, is cut by the mode (clipping or one of the truncating ones). The alignment is that of all paragraphs, whose
   styles have no part in it. A clipped line which is centred or right aligned goes over the left edge too. */
- (instancetype)initWithAttributedString:(NSAttributedString *)string
                                    size:(NSSize)size
                                 wrapped:(BOOL)wrapped
                                 cutMode:(NSUInteger)cutMode
                               alignment:(NSTextAlignment)alignment;
- (instancetype)init NS_UNAVAILABLE;

@property (readonly, copy) NSArray<_CRTextLayoutLine *> *lines;
/* The extent of the lines: the right edge of the widest one and the bottom of the last one */
@property (readonly) NSSize size;

/* Draws with the top left corner at `origin` of the user space of the context, whose y axis points down. With the
   clipping line break mode the text is clipped to the width. */
- (void)drawAtPoint:(NSPoint)origin inContext:(CGContextRef)context;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_CRTEXTLAYOUT_H */
