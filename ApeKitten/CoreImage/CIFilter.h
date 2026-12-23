/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_COREIMAGE_CIFILTER_H
#define APEKITTEN_COREIMAGE_CIFILTER_H

#import <Foundation/Foundation.h>

extern NSString *const kCIInputRadiusKey;

@interface CIImage : NSObject <NSCopying>
@end

@interface CIFilter : NSObject <NSCopying>
@property (nonatomic, copy) NSString *name;
@property (nonatomic, strong) CIImage *inputImage;
@property (readonly, strong) CIImage *outputImage;
+ (CIFilter *)filterWithName:(NSString *)name;
- (void)setDefaults;
- (void)setValue:(id)value forKey:(NSString *)key;
@end

#endif /* APEKITTEN_COREIMAGE_CIFILTER_H */
