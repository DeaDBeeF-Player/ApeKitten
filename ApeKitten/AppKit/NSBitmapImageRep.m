/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/AppKit.h>
#import <stdlib.h>

@implementation NSBitmapImageRep {
    NSInteger _w;
    NSInteger _h;
    unsigned char *_data;
}

- (instancetype)initWithBitmapDataPlanes:(unsigned char **)planes
                              pixelsWide:(NSInteger)width
                              pixelsHigh:(NSInteger)height
                           bitsPerSample:(NSInteger)bps
                         samplesPerPixel:(NSInteger)spp
                                hasAlpha:(BOOL)alpha
                                isPlanar:(BOOL)isPlanar
                          colorSpaceName:(NSString *)colorSpaceName
                             bytesPerRow:(NSInteger)rBytes
                            bitsPerPixel:(NSInteger)pBits {
    (void)planes; (void)bps; (void)alpha; (void)isPlanar; (void)colorSpaceName; (void)pBits;
    self = [super init];
    if (self) {
        _w = width > 0 ? width : 1;
        _h = height > 0 ? height : 1;
        NSInteger stride = rBytes > 0 ? rBytes : (_w * (spp > 0 ? spp : 4));
        _data = (unsigned char *)calloc((size_t)(stride * _h), 1);
    }
    return self;
}

- (void)dealloc {
    free(_data);
}

- (NSInteger)pixelsWide { return _w; }
- (NSInteger)pixelsHigh { return _h; }
- (unsigned char *)bitmapData { return _data; }

@end
