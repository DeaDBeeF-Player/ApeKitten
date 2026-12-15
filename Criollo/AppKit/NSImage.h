#ifndef CRIOLLO_APPKIT_NSIMAGE_H
#define CRIOLLO_APPKIT_NSIMAGE_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

@class NSGraphicsContext;

@interface NSImage : NSObject

@property (readonly) NSSize size;

+ (NSImage *)imageNamed:(NSString *)name;
- (instancetype)initWithData:(NSData *)data;
+ (NSImage *)imageWithSize:(NSSize)size
                   flipped:(BOOL)drawingHandlerShouldBeCalledWithFlippedContext
            drawingHandler:(BOOL (^)(NSRect dstRect))drawingHandler;
- (CGImageRef)CGImageForProposedRect:(NSRect *)proposedDestRect
                             context:(NSGraphicsContext *)referenceContext
                               hints:(NSDictionary *)hints;

@end

#endif /* CRIOLLO_APPKIT_NSIMAGE_H */
