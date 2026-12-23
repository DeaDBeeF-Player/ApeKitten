/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPKIT_NSIMAGE_H
#define APEKITTEN_APPKIT_NSIMAGE_H

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

@class NSGraphicsContext;

@interface NSImage : NSObject <NSCopying>

@property (nonatomic, assign) NSSize size;
@property (nonatomic, assign, getter=isTemplate) BOOL template;

+ (nullable NSImage *)imageNamed:(NSString *)name;
+ (nullable NSImage *)imageWithSystemSymbolName:(NSString *)name
              accessibilityDescription:(nullable NSString *)description;
- (instancetype)initWithSize:(NSSize)size NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithData:(NSData *)data;
- (instancetype)initWithCGImage:(CGImageRef)cgImage size:(NSSize)size;
- (nullable instancetype)initWithContentsOfFile:(NSString *)fileName;
- (nullable instancetype)initByReferencingFile:(NSString *)fileName;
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
             hints:(nullable NSDictionary *)hints;
- (nullable CGImageRef)CGImageForProposedRect:(nullable NSRect *)proposedDestRect
                             context:(nullable NSGraphicsContext *)referenceContext
                               hints:(nullable NSDictionary *)hints;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_APPKIT_NSIMAGE_H */
