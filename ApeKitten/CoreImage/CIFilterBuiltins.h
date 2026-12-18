/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_COREIMAGE_CIFILTERBUILTINS_H
#define APEKITTEN_COREIMAGE_CIFILTERBUILTINS_H

#import <CoreImage/CIFilter.h>

@protocol CIGaussianBlur <NSObject>
@property (nonatomic, strong) CIImage *inputImage;
@property (nonatomic, assign) float radius;
@property (readonly, strong) CIImage *outputImage;
@end

@interface CIFilter (Builtins)
+ (CIFilter<CIGaussianBlur> *)gaussianBlurFilter;
@end

#endif /* APEKITTEN_COREIMAGE_CIFILTERBUILTINS_H */
