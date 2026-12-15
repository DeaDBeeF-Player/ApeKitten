#ifndef CRIOLLO_APPKIT_NSGRAPHICSCONTEXT_H
#define CRIOLLO_APPKIT_NSGRAPHICSCONTEXT_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

@interface NSGraphicsContext : NSObject

@property (readonly) CGContextRef CGContext;

+ (NSGraphicsContext *)currentContext;
- (void)saveGraphicsState;
- (void)restoreGraphicsState;

@end

extern void NSRectFill(NSRect rect);

@interface NSString (NSStringDrawing)
- (void)drawAtPoint:(NSPoint)point withAttributes:(NSDictionary *)attrs;
- (void)drawInRect:(NSRect)rect withAttributes:(NSDictionary *)attrs;
- (NSSize)sizeWithAttributes:(NSDictionary *)attrs;
@end

@interface NSAttributedString (NSAttributedStringDrawing)
- (void)drawAtPoint:(NSPoint)point;
- (void)drawInRect:(NSRect)rect;
- (NSSize)size;
@end

#endif /* CRIOLLO_APPKIT_NSGRAPHICSCONTEXT_H */
