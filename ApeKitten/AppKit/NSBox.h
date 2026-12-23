/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSBOX_H
#define APEKITTEN_APPKIT_NSBOX_H

#import <AppKit/NSView.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, NSBoxType) {
    NSBoxPrimary = 0,
    NSBoxSecondary = 1,
    NSBoxSeparator = 2,
    NSBoxOldStyle = 3,
    NSBoxCustom = 4
} NS_SWIFT_NAME(NSBox.BoxType);

typedef NS_ENUM(NSUInteger, NSTitlePosition) {
    NSNoTitle = 0,
    NSAboveTop = 1,
    NSAtTop = 2,
    NSBelowTop = 3,
    NSAboveBottom = 4,
    NSAtBottom = 5,
    NSBelowBottom = 6
} NS_SWIFT_NAME(NSBox.TitlePosition);

@class NSColor, NSFont;

@interface NSBox : NSView
/* A box of any type but NSBoxSeparator is a view which draws its background and border and holds subviews: the ones
   added to the box itself, and the ones of contentView, a view inside the box, inset by contentViewMargins. NSBoxSeparator
   is a line. */
@property (nonatomic, assign) NSBoxType boxType;
@property (nonatomic, strong) NSColor *borderColor;
/* NSBoxCustom only: the background, the border width (default 1), the corner radius (default 0) */
@property (nonatomic, strong) NSColor *fillColor;
@property (nonatomic, assign) CGFloat borderWidth;
@property (nonatomic, assign) CGFloat cornerRadius;
@property (nullable, nonatomic, strong) NSView *contentView;
@property (nonatomic, assign) NSSize contentViewMargins; /* default 5, 5 */
/* The title, "Title" at the top (NSAtTop) until the program sets another or NSNoTitle, as in AppKit. The border and the
   content view leave room for it. A box of the type NSBoxCustom keeps its title but does not show it, a separator has
   no room for one. */
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) NSTitlePosition titlePosition;
@property (null_resettable, nonatomic, strong) NSFont *titleFont; /* default: the small system font, 11 */
/* In the box's coordinates, from the bottom left; titleRect is empty when no title shows */
@property (nonatomic, readonly) NSRect titleRect;
@property (nonatomic, readonly) NSRect borderRect;
/* Makes the box as large as the subviews of its content view (by their frames) and its title need */
- (void)sizeToFit;
@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSBOX_H */
