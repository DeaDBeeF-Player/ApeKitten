#ifndef CRIOLLO_APPKIT_NSIMAGE_H
#define CRIOLLO_APPKIT_NSIMAGE_H

#import <Foundation/Foundation.h>

@interface NSImage : NSObject

@property (readonly) NSSize size;

- (instancetype)initWithData:(NSData *)data;
+ (NSImage *)imageWithSize:(NSSize)size
                   flipped:(BOOL)drawingHandlerShouldBeCalledWithFlippedContext
            drawingHandler:(BOOL (^)(NSRect dstRect))drawingHandler;

@end

#endif /* CRIOLLO_APPKIT_NSIMAGE_H */
