#ifndef CRIOLLO_APPKIT_NSIMAGE_H
#define CRIOLLO_APPKIT_NSIMAGE_H

#import <Foundation/Foundation.h>

@interface NSImage : NSObject

@property (readonly) NSSize size;

- (instancetype)initWithData:(NSData *)data;

@end

#endif /* CRIOLLO_APPKIT_NSIMAGE_H */
