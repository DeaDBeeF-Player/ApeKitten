/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSIMAGE_H
#define APEKITTEN_APPKIT_NSIMAGE_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

@class NSGraphicsContext;

@interface NSImage : NSObject

@property (nonatomic, assign) NSSize size;
@property (nonatomic, assign, getter=isTemplate) BOOL template;

+ (NSImage *)imageNamed:(NSString *)name;
+ (NSImage *)imageWithSystemSymbolName:(NSString *)name
              accessibilityDescription:(NSString *)description;
- (instancetype)initWithSize:(NSSize)size;
- (instancetype)initWithData:(NSData *)data;
- (instancetype)initWithContentsOfFile:(NSString *)fileName;
- (instancetype)initByReferencingFile:(NSString *)fileName;
+ (NSImage *)imageWithSize:(NSSize)size
                   flipped:(BOOL)drawingHandlerShouldBeCalledWithFlippedContext
            drawingHandler:(BOOL (^)(NSRect dstRect))drawingHandler;
- (void)lockFocus;
- (void)lockFocusFlipped:(BOOL)flipped;
- (void)unlockFocus;
- (void)addRepresentation:(id)imageRep;
- (void)drawInRect:(NSRect)rect;
- (void)drawAtPoint:(NSPoint)point
           fromRect:(NSRect)fromRect
          operation:(NSUInteger)op
           fraction:(CGFloat)delta;
- (void)drawInRect:(NSRect)dstSpacePortionRect
          fromRect:(NSRect)srcSpacePortionRect
         operation:(NSUInteger)op
          fraction:(CGFloat)delta;
- (void)drawInRect:(NSRect)dstSpacePortionRect
          fromRect:(NSRect)srcSpacePortionRect
         operation:(NSUInteger)op
          fraction:(CGFloat)delta
    respectFlipped:(BOOL)respectContextIsFlipped
             hints:(NSDictionary *)hints;
- (CGImageRef)CGImageForProposedRect:(NSRect *)proposedDestRect
                             context:(NSGraphicsContext *)referenceContext
                               hints:(NSDictionary *)hints;

@end

#endif /* APEKITTEN_APPKIT_NSIMAGE_H */
