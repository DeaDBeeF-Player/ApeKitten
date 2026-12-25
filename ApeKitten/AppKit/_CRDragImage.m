/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The picture which follows the pointer during a drag, for every backend: a picture of a view and what is in it (a
 * row of a table), and the picture of the dragging items put together (their pictures where their frames put them,
 * seen through, with the number of the items when one picture stands for several). The backends take the picture and
 * show it with what they have (a GTK 3 drag icon, a GTK 4 drag icon, a window of Windows).
 */

#import "_CRView.h"
#import "backend/_crb_drawing.h"
#import <objc/runtime.h>

/* The pictures of a drag are about as big as a few rows */
#define CR_DRAG_PICTURE_MAX_WIDTH 800.0
#define CR_DRAG_PICTURE_MAX_HEIGHT 600.0
/* A picture which stands for several items has the count in a circle at its corner */
#define CR_DRAG_BADGE 18.0
/* How much of the rows shows through, as AppKit draws the images of dragged rows */
#define CR_DRAG_FRACTION 0.75

/* Does the class of the view draw something of its own (a drawRect:)? */
static BOOL _cr_view_draws(NSView *view) {
    return class_getMethodImplementation(object_getClass(view), @selector(drawRect:)) !=
           class_getMethodImplementation([NSView class], @selector(drawRect:));
}

/* The text of a field, as its cell shows it: the attributed string when it has attributes of its own, else the string
   with the font, the colour and the alignment of the field, cut with an ellipsis at the end */
static void _cr_draw_field_text(NSTextField *field, NSRect rect, BOOL selected) {
    NSAttributedString *attributed = field.attributedStringValue;
    NSString *string = field.stringValue;
    if (string.length == 0 && attributed.length == 0) return;
    NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
    style.alignment = field.alignment;
    style.lineBreakMode = NSLineBreakByTruncatingTail;
    NSFont *font = field.font ?: [NSFont systemFontOfSize:[NSFont systemFontSize]];
    NSColor *color = selected ? [NSColor alternateSelectedControlTextColor] : (field.textColor ?: [NSColor labelColor]);
    NSDictionary *attributes = @{ NSFontAttributeName : font, NSForegroundColorAttributeName : color,
                                  NSParagraphStyleAttributeName : style };
    /* a single line in the middle of the field's height, with the small inset the labels of the cells have */
    NSSize line = [string sizeWithAttributes:attributes];
    NSRect target = NSInsetRect(rect, 2.0, 0.0);
    if (line.height < target.size.height) {
        target.origin.y += (target.size.height - line.height) / 2.0;
        target.size.height = line.height;
    }
    [string drawInRect:target withAttributes:attributes];
}

/* A view which the toolkit draws: a button with its mark, a slider, a pop-up button. (A table is a control too, but it
   is drawn by its rows.) */
static BOOL _cr_view_is_native(NSView *view) {
    return ([view isKindOfClass:[NSControl class]] && ![view isKindOfClass:[NSTableView class]]) ||
           [view isKindOfClass:[NSProgressIndicator class]];
}

/* What the toolkit draws of the view, into rect */
static void _cr_draw_native(NSView *view, NSRect rect, BOOL flipped) {
    CRViewPeer peer = [view _peer];
    if (!peer) return;
    CGContextRef c = NSGraphicsContext.currentContext.CGContext;
    CGContextSaveGState(c);
    /* (the peer draws from its top left corner, y pointing down) */
    CGContextTranslateCTM(c, rect.origin.x, flipped ? rect.origin.y : NSMaxY(rect));
    if (!flipped) {
        CGContextScaleCTM(c, 1.0, -1.0);
        _crb_set_flipped(c, YES);
    }
    _crb_view_paint_picture(peer, c);
    CGContextRestoreGState(c);
}

/* Draws the view (at rect in the coordinates of the root, which the context draws in) and its subviews. Text fields and
   image views are drawn from their model, as they would be seen; the other controls by the toolkit, as they look on the
   screen; the rest by their drawRect:. The background of a row is not drawn (the picture of a dragged row has no
   highlight), only a selected row gets the colour of the selection. The colours which one of them sets are not for the views
   drawn after it: each starts with those from before, as on the screen. */
static void _cr_snapshot_draw(NSView *root, NSView *view, BOOL selected) {
    if (view.isHidden) return;
    NSRect rect = [root convertRect:view.bounds fromView:view];
    if ([view isKindOfClass:[NSTextField class]]) {
        NSTextField *field = (NSTextField *)view;
        [NSGraphicsContext saveGraphicsState];
        if (field.drawsBackground && field.backgroundColor) {
            [field.backgroundColor setFill];
            NSRectFill(rect);
        }
        _cr_draw_field_text(field, rect, selected);
        [NSGraphicsContext restoreGraphicsState];
        return;
    }
    if ([view isKindOfClass:[NSImageView class]]) {
        NSImage *image = ((NSImageView *)view).image;
        if (image && image.size.width > 0 && image.size.height > 0) {
            /* as small as the view makes it, centred, never bigger than the image */
            NSSize size = image.size;
            CGFloat scale = MIN(1.0, MIN(rect.size.width / size.width, rect.size.height / size.height));
            NSSize shown = NSMakeSize(size.width * scale, size.height * scale);
            NSRect target = NSMakeRect(NSMidX(rect) - shown.width / 2.0, NSMidY(rect) - shown.height / 2.0,
                                       shown.width, shown.height);
            [image drawInRect:target fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0
                respectFlipped:YES hints:nil];
        }
        return;
    }
    if (_cr_view_is_native(view)) {
        _cr_draw_native(view, rect, root.isFlipped);
        return;
    }
    if ([view isKindOfClass:[NSTableRowView class]]) {
        if (((NSTableRowView *)view).selected) {
            [NSGraphicsContext saveGraphicsState];
            [[NSColor selectedContentBackgroundColor] setFill];
            NSRectFill(rect);
            [NSGraphicsContext restoreGraphicsState];
        }
    } else if (_cr_view_draws(view) && ![view isKindOfClass:[NSControl class]] && view.isFlipped == root.isFlipped) {
        [NSGraphicsContext saveGraphicsState];
        CGContextTranslateCTM(NSGraphicsContext.currentContext.CGContext, rect.origin.x, rect.origin.y);
        [view drawRect:view.bounds];
        [NSGraphicsContext restoreGraphicsState];
    }
    if ([view isKindOfClass:[NSTableRowView class]]) selected = ((NSTableRowView *)view).selected;
    for (NSView *sub in view.subviews) _cr_snapshot_draw(root, sub, selected);
}

NSImage *_CRViewSnapshotImage(NSView *view, NSRect rect) {
    NSRect bounds = view.bounds;
    CGFloat left = MAX(NSMinX(rect), NSMinX(bounds)), top = MAX(NSMinY(rect), NSMinY(bounds));
    CGFloat right = MIN(NSMaxX(rect), NSMaxX(bounds)), bottom = MIN(NSMaxY(rect), NSMaxY(bounds));
    rect = NSMakeRect(left, top, right - left, bottom - top);
    if (right <= left || bottom <= top || rect.size.width < 1.0 || rect.size.height < 1.0) return nil;
    BOOL flipped = view.isFlipped;
    return [NSImage imageWithSize:rect.size flipped:flipped drawingHandler:^BOOL(NSRect target) {
        (void)target;
        CGContextRef c = NSGraphicsContext.currentContext.CGContext;
        CGContextSaveGState(c);
        CGContextTranslateCTM(c, -rect.origin.x, -rect.origin.y);
        _cr_snapshot_draw(view, view, NO);
        CGContextRestoreGState(c);
        return YES;
    }];
}

/* A piece of the picture: an image and where it goes (in the coordinates of the view; the origin is the top left
   corner for a flipped view, else the bottom left) */
@interface _CRDragPiece : NSObject
@property (nonatomic, strong) NSImage *image;
@property (nonatomic, assign) NSRect frame;
@end
@implementation _CRDragPiece
@end

/* The pieces of the pictures of the items (their image components, which sit in the item's dragging frame with the
   origin at its bottom left), as many as fit, and the rectangle they take up together. An item with no pieces (no
   picture, or an empty array of components) takes no room. */
static NSArray<_CRDragPiece *> *_cr_pictured_items(NSView *view, NSArray<NSDraggingItem *> *items, NSRect *bounds) {
    BOOL flipped = view.isFlipped;
    NSMutableArray<_CRDragPiece *> *shown = [NSMutableArray array];
    for (NSDraggingItem *item in items) {
        NSRect itemFrame = item.draggingFrame;
        for (NSDraggingImageComponent *component in item.imageComponents) {
            if (![component.contents isKindOfClass:[NSImage class]]) continue;
            NSRect cf = component.frame;
            if (cf.size.width <= 0 || cf.size.height <= 0) continue;
            CGFloat y = flipped ? itemFrame.origin.y + (itemFrame.size.height - NSMaxY(cf)) : itemFrame.origin.y + cf.origin.y;
            NSRect frame = NSMakeRect(itemFrame.origin.x + cf.origin.x, y, cf.size.width, cf.size.height);
            NSRect both = frame;
            if (shown.count) {
                CGFloat left = MIN(NSMinX(*bounds), NSMinX(frame)), bottom = MIN(NSMinY(*bounds), NSMinY(frame));
                CGFloat right = MAX(NSMaxX(*bounds), NSMaxX(frame)), top = MAX(NSMaxY(*bounds), NSMaxY(frame));
                both = NSMakeRect(left, bottom, right - left, top - bottom);
                if (both.size.height > CR_DRAG_PICTURE_MAX_HEIGHT || both.size.width > CR_DRAG_PICTURE_MAX_WIDTH) continue;
            }
            *bounds = both;
            _CRDragPiece *piece = [[_CRDragPiece alloc] init];
            piece.image = component.contents;
            piece.frame = frame;
            [shown addObject:piece];
        }
    }
    return shown;
}

NSImage *_CRDragPicture(NSView *view, NSArray<NSDraggingItem *> *items, NSPoint *origin) {
    NSRect bounds = NSZeroRect;
    NSArray<_CRDragPiece *> *shown = _cr_pictured_items(view, items, &bounds);
    if (shown.count == 0) return nil;
    BOOL flipped = view.isFlipped;
    NSUInteger count = items.count;
    CGFloat badge = count > 1 ? CR_DRAG_BADGE : 0;
    NSSize size = NSMakeSize(bounds.size.width + badge / 2, bounds.size.height + badge / 2);
    if (origin) {
        *origin = NSMakePoint(bounds.origin.x, flipped ? bounds.origin.y - badge / 2 : NSMaxY(bounds) + badge / 2);
    }
    return [NSImage imageWithSize:size flipped:YES drawingHandler:^BOOL(NSRect target) {
        (void)target;
        for (_CRDragPiece *piece in shown) {
            NSRect frame = piece.frame;
            CGFloat top = flipped ? frame.origin.y - bounds.origin.y : NSMaxY(bounds) - NSMaxY(frame);
            [piece.image drawInRect:NSMakeRect(frame.origin.x - bounds.origin.x,
                                                                    top + badge / 2, frame.size.width,
                                                                    frame.size.height)
                                                fromRect:NSZeroRect
                                               operation:NSCompositingOperationSourceOver
                                                fraction:CR_DRAG_FRACTION
                                          respectFlipped:YES
                                                   hints:nil];
        }
        if (badge > 0) {
            NSString *text = [NSString stringWithFormat:@"%lu", (unsigned long)count];
            NSDictionary *attributes = @{ NSFontAttributeName : [NSFont boldSystemFontOfSize:11],
                                          NSForegroundColorAttributeName : [NSColor whiteColor] };
            NSSize textSize = [text sizeWithAttributes:attributes];
            CGFloat width = MAX(badge, textSize.width + 8);
            NSRect circle = NSMakeRect(size.width - width, 0, width, badge);
            [[NSColor systemRedColor] setFill];
            [[NSBezierPath bezierPathWithRoundedRect:circle xRadius:badge / 2 yRadius:badge / 2] fill];
            [text drawAtPoint:NSMakePoint(NSMidX(circle) - textSize.width / 2, NSMidY(circle) - textSize.height / 2)
                withAttributes:attributes];
        }
        return YES;
    }];
}

NSPoint _CRDragPictureHotspot(NSView *view, NSEvent *event, NSPoint origin, NSSize size) {
    NSPoint hot = NSMakePoint(size.width / 2.0, size.height / 2.0);
    if (!event) return hot;
    NSPoint at = [view convertPoint:event.locationInWindow fromView:nil];
    CGFloat x = at.x - origin.x;
    CGFloat y = view.isFlipped ? at.y - origin.y : origin.y - at.y;
    if (x >= 0.0 && x <= size.width && y >= 0.0 && y <= size.height) hot = NSMakePoint(x, y);
    return hot;
}
