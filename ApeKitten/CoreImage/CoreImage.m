/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <CoreImage/CIFilterBuiltins.h>

NSString *const kCIInputRadiusKey = @"inputRadius";

@implementation CIImage
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return self;
}
@end

@interface _CRCIGaussianBlurFilter : CIFilter <CIGaussianBlur>
@property (nonatomic, assign) float radius;
@end

@implementation _CRCIGaussianBlurFilter

- (id)copyWithZone:(NSZone *)zone {
    _CRCIGaussianBlurFilter *copy = [super copyWithZone:zone];
    copy.radius = _radius;
    return copy;
}

@end

@implementation CIFilter

+ (CIFilter *)filterWithName:(NSString *)name {
    CIFilter *f = [[CIFilter alloc] init];
    f.name = name;
    return f;
}

+ (CIFilter<CIGaussianBlur> *)gaussianBlurFilter {
    _CRCIGaussianBlurFilter *f = [[_CRCIGaussianBlurFilter alloc] init];
    f.name = @"CIGaussianBlur";
    return f;
}

- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    CIFilter *copy = [[[self class] alloc] init];
    copy.name = _name;
    copy.inputImage = _inputImage;
    return copy;
}

- (CIImage *)outputImage {
    return nil;
}

- (void)setDefaults {}

- (void)setValue:(id)value forKey:(NSString *)key {
    (void)value;
    (void)key;
}

@end
