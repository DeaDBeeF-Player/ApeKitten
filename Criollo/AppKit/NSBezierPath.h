#ifndef CRIOLLO_APPKIT_NSBEZIERPATH_H
#define CRIOLLO_APPKIT_NSBEZIERPATH_H

#import <Foundation/Foundation.h>

@interface NSBezierPath : NSObject

@property (nonatomic, assign) CGFloat lineWidth;

+ (NSBezierPath *)bezierPath;
+ (NSBezierPath *)bezierPathWithRect:(NSRect)rect;
+ (NSBezierPath *)bezierPathWithOvalInRect:(NSRect)rect;
+ (void)fillRect:(NSRect)rect;

- (void)moveToPoint:(NSPoint)point;
- (void)lineToPoint:(NSPoint)point;
- (void)stroke;
- (void)fill;

@end

#endif /* CRIOLLO_APPKIT_NSBEZIERPATH_H */
