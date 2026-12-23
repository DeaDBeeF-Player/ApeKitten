/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/AppKit.h>
#import <stdlib.h>
#import <string.h>

@implementation NSBitmapImageRep {
    NSInteger _w;
    NSInteger _h;
    size_t _length;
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
        _length = (size_t)(stride * _h);
        _data = (unsigned char *)calloc(_length, 1);
    }
    return self;
}

/* With pixels of its own */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    NSBitmapImageRep *copy = [[[self class] alloc] init];
    copy->_w = _w;
    copy->_h = _h;
    copy->_data = _data ? (unsigned char *)malloc(_length) : NULL;
    if (copy->_data) {
        memcpy(copy->_data, _data, _length);
        copy->_length = _length;
    }
    return copy;
}

- (void)dealloc {
    free(_data);
}

- (NSInteger)pixelsWide { return _w; }
- (NSInteger)pixelsHigh { return _h; }
- (unsigned char *)bitmapData { return _data; }

@end
