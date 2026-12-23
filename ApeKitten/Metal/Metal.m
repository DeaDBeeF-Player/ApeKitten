/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Metal/Metal.h>

NSString *const MTLLibraryErrorDomain = @"MTLLibraryErrorDomain";

id<MTLDevice> MTLCreateSystemDefaultDevice(void) {
    return nil;
}

/* --- MTLTextureDescriptor --- */

@implementation MTLTextureDescriptor

- (instancetype)init {
    self = [super init];
    if (self) {
        _textureType = MTLTextureType2D;
        _pixelFormat = MTLPixelFormatRGBA8Unorm;
        _width = 1;
        _height = 1;
        _depth = 1;
        _mipmapLevelCount = 1;
        _storageMode = MTLStorageModeShared;
        _usage = MTLTextureUsageShaderRead;
    }
    return self;
}

+ (MTLTextureDescriptor *)texture2DDescriptorWithPixelFormat:(MTLPixelFormat)pixelFormat
                                                       width:(NSUInteger)width
                                                      height:(NSUInteger)height
                                                   mipmapped:(BOOL)mipmapped {
    (void)mipmapped;
    MTLTextureDescriptor *desc = [[MTLTextureDescriptor alloc] init];
    desc.textureType = MTLTextureType2D;
    desc.pixelFormat = pixelFormat;
    desc.width = width;
    desc.height = height;
    return desc;
}

- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    MTLTextureDescriptor *copy = [[[self class] alloc] init];
    copy->_textureType = _textureType;
    copy->_pixelFormat = _pixelFormat;
    copy->_width = _width;
    copy->_height = _height;
    copy->_depth = _depth;
    copy->_mipmapLevelCount = _mipmapLevelCount;
    copy->_storageMode = _storageMode;
    copy->_usage = _usage;
    return copy;
}

@end

/* --- MTLRenderPipelineColorAttachmentDescriptor --- */

@implementation MTLRenderPipelineColorAttachmentDescriptor

- (instancetype)init {
    self = [super init];
    if (self) {
        _pixelFormat = MTLPixelFormatInvalid;
        _blendingEnabled = NO;
        _sourceRGBBlendFactor = MTLBlendFactorOne;
        _destinationRGBBlendFactor = MTLBlendFactorZero;
        _rgbBlendOperation = MTLBlendOperationAdd;
        _sourceAlphaBlendFactor = MTLBlendFactorOne;
        _destinationAlphaBlendFactor = MTLBlendFactorZero;
        _alphaBlendOperation = MTLBlendOperationAdd;
        _writeMask = MTLColorWriteMaskAll;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    MTLRenderPipelineColorAttachmentDescriptor *copy = [[[self class] alloc] init];
    copy->_pixelFormat = _pixelFormat;
    copy->_blendingEnabled = _blendingEnabled;
    copy->_sourceRGBBlendFactor = _sourceRGBBlendFactor;
    copy->_destinationRGBBlendFactor = _destinationRGBBlendFactor;
    copy->_rgbBlendOperation = _rgbBlendOperation;
    copy->_sourceAlphaBlendFactor = _sourceAlphaBlendFactor;
    copy->_destinationAlphaBlendFactor = _destinationAlphaBlendFactor;
    copy->_alphaBlendOperation = _alphaBlendOperation;
    copy->_writeMask = _writeMask;
    return copy;
}

@end

/* --- MTLRenderPipelineColorAttachmentDescriptorArray --- */

#define CR_MTL_MAX_COLOR_ATTACHMENTS 8

@implementation MTLRenderPipelineColorAttachmentDescriptorArray {
    NSMutableArray *_attachments;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _attachments = [NSMutableArray arrayWithCapacity:CR_MTL_MAX_COLOR_ATTACHMENTS];
        for (NSUInteger i = 0; i < CR_MTL_MAX_COLOR_ATTACHMENTS; i++) {
            [_attachments addObject:[[MTLRenderPipelineColorAttachmentDescriptor alloc] init]];
        }
    }
    return self;
}

- (MTLRenderPipelineColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)attachmentIndex {
    if (attachmentIndex >= CR_MTL_MAX_COLOR_ATTACHMENTS) {
        return nil;
    }
    return [_attachments objectAtIndex:attachmentIndex];
}

- (void)setObject:(MTLRenderPipelineColorAttachmentDescriptor *)attachment atIndexedSubscript:(NSUInteger)attachmentIndex {
    if (attachmentIndex >= CR_MTL_MAX_COLOR_ATTACHMENTS) {
        return;
    }
    if (!attachment) {
        attachment = [[MTLRenderPipelineColorAttachmentDescriptor alloc] init];
    }
    [_attachments replaceObjectAtIndex:attachmentIndex withObject:attachment];
}

@end

/* --- MTLRenderPipelineDescriptor --- */

@implementation MTLRenderPipelineDescriptor {
    MTLRenderPipelineColorAttachmentDescriptorArray *_colorAttachments;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _colorAttachments = [[MTLRenderPipelineColorAttachmentDescriptorArray alloc] init];
    }
    return self;
}

- (MTLRenderPipelineColorAttachmentDescriptorArray *)colorAttachments {
    return _colorAttachments;
}

/* With attachments of its own */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    MTLRenderPipelineDescriptor *copy = [[[self class] alloc] init];
    copy->_label = [_label copy];
    copy->_vertexFunction = _vertexFunction;
    copy->_fragmentFunction = _fragmentFunction;
    copy->_depthAttachmentPixelFormat = _depthAttachmentPixelFormat;
    for (NSUInteger i = 0; i < CR_MTL_MAX_COLOR_ATTACHMENTS; i++) {
        copy->_colorAttachments[i] = [_colorAttachments[i] copy];
    }
    return copy;
}

- (void)reset {
    _label = nil;
    _vertexFunction = nil;
    _fragmentFunction = nil;
    _depthAttachmentPixelFormat = MTLPixelFormatInvalid;
    _colorAttachments = [[MTLRenderPipelineColorAttachmentDescriptorArray alloc] init];
}

@end

/* --- MTLRenderPassAttachmentDescriptor --- */

@implementation MTLRenderPassAttachmentDescriptor

- (instancetype)init {
    self = [super init];
    if (self) {
        _loadAction = MTLLoadActionDontCare;
        _storeAction = MTLStoreActionDontCare;
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    MTLRenderPassAttachmentDescriptor *copy = [[[self class] alloc] init];
    copy->_texture = _texture;
    copy->_loadAction = _loadAction;
    copy->_storeAction = _storeAction;
    return copy;
}

@end

@implementation MTLRenderPassColorAttachmentDescriptor

- (instancetype)init {
    self = [super init];
    if (self) {
        _clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 1.0);
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone {
    MTLRenderPassColorAttachmentDescriptor *copy = [super copyWithZone:zone];
    copy->_clearColor = _clearColor;
    return copy;
}

@end

/* --- MTLRenderPassColorAttachmentDescriptorArray --- */

@implementation MTLRenderPassColorAttachmentDescriptorArray {
    NSMutableArray *_attachments;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _attachments = [NSMutableArray arrayWithCapacity:CR_MTL_MAX_COLOR_ATTACHMENTS];
        for (NSUInteger i = 0; i < CR_MTL_MAX_COLOR_ATTACHMENTS; i++) {
            [_attachments addObject:[[MTLRenderPassColorAttachmentDescriptor alloc] init]];
        }
    }
    return self;
}

- (MTLRenderPassColorAttachmentDescriptor *)objectAtIndexedSubscript:(NSUInteger)attachmentIndex {
    if (attachmentIndex >= CR_MTL_MAX_COLOR_ATTACHMENTS) {
        return nil;
    }
    return [_attachments objectAtIndex:attachmentIndex];
}

- (void)setObject:(MTLRenderPassColorAttachmentDescriptor *)attachment atIndexedSubscript:(NSUInteger)attachmentIndex {
    if (attachmentIndex >= CR_MTL_MAX_COLOR_ATTACHMENTS) {
        return;
    }
    if (!attachment) {
        attachment = [[MTLRenderPassColorAttachmentDescriptor alloc] init];
    }
    [_attachments replaceObjectAtIndex:attachmentIndex withObject:attachment];
}

@end

/* --- MTLRenderPassDescriptor --- */

@implementation MTLRenderPassDescriptor {
    MTLRenderPassColorAttachmentDescriptorArray *_colorAttachments;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _colorAttachments = [[MTLRenderPassColorAttachmentDescriptorArray alloc] init];
    }
    return self;
}

+ (MTLRenderPassDescriptor *)renderPassDescriptor {
    return [[MTLRenderPassDescriptor alloc] init];
}

- (MTLRenderPassColorAttachmentDescriptorArray *)colorAttachments {
    return _colorAttachments;
}

/* With attachments of its own (of the same textures) */
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    MTLRenderPassDescriptor *copy = [[[self class] alloc] init];
    for (NSUInteger i = 0; i < CR_MTL_MAX_COLOR_ATTACHMENTS; i++) {
        copy->_colorAttachments[i] = [_colorAttachments[i] copy];
    }
    return copy;
}

@end
