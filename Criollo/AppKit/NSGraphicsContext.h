#ifndef CRIOLLO_APPKIT_NSGRAPHICSCONTEXT_H
#define CRIOLLO_APPKIT_NSGRAPHICSCONTEXT_H

#import <Foundation/Foundation.h>

@interface NSGraphicsContext : NSObject

+ (NSGraphicsContext *)currentContext;
- (void)saveGraphicsState;
- (void)restoreGraphicsState;

@end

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
