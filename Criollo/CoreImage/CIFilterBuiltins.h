#ifndef CRIOLLO_COREIMAGE_CIFILTERBUILTINS_H
#define CRIOLLO_COREIMAGE_CIFILTERBUILTINS_H

#import <CoreImage/CIFilter.h>

@protocol CIGaussianBlur <NSObject>
@property (nonatomic, strong) CIImage *inputImage;
@property (nonatomic, assign) float radius;
@property (readonly, strong) CIImage *outputImage;
@end

@interface CIFilter (Builtins)
+ (CIFilter<CIGaussianBlur> *)gaussianBlurFilter;
@end

#endif /* CRIOLLO_COREIMAGE_CIFILTERBUILTINS_H */
