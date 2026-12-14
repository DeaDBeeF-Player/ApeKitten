#ifndef CRIOLLO_APPKIT_NSVIEW_H
#define CRIOLLO_APPKIT_NSVIEW_H

#import <Foundation/Foundation.h>

static const CGFloat NSViewNoIntrinsicMetric = -1.0;

@class NSView;

@interface NSLayoutConstraint : NSObject
@property (nonatomic, assign, getter=isActive) BOOL active;
@end

@interface NSLayoutDimension : NSObject
- (NSLayoutConstraint *)constraintEqualToConstant:(CGFloat)c;
@end

@interface NSView : NSObject

@property (nonatomic, assign) NSRect frame;
@property (nonatomic, readonly) NSRect bounds;
@property (nonatomic, readonly) NSSize intrinsicContentSize;
@property (nonatomic, assign) BOOL translatesAutoresizingMaskIntoConstraints;
@property (nonatomic, readonly) NSLayoutDimension *widthAnchor;
@property (nonatomic, readonly) NSLayoutDimension *heightAnchor;

- (instancetype)initWithFrame:(NSRect)frameRect;
- (void)setNeedsDisplay:(BOOL)flag;
- (void)drawRect:(NSRect)dirtyRect;

@end

#endif /* CRIOLLO_APPKIT_NSVIEW_H */
