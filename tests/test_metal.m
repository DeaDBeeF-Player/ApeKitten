/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Cocoa/Cocoa.h>
#import <CoreImage/CIFilterBuiltins.h>
#import <Metal/Metal.h>
#import <simd/simd.h>
#import <AppKit/gtk/_cr_gtk.h>
#import "test_harness.h"

static void pump_metal_events(int iterations) {
    for (int i = 0; i < iterations; i++) {
        while (g_main_context_pending(NULL)) {
            g_main_context_iteration(NULL, FALSE);
        }
        g_usleep(5000);
    }
}

@interface TestMetalView : NSView
@property (nonatomic, assign) BOOL backingPropertiesCalled;
@end

@implementation TestMetalView

- (CALayer *)makeBackingLayer {
    CAMetalLayer *metalLayer = [CAMetalLayer layer];
    metalLayer.device = MTLCreateSystemDefaultDevice();
    metalLayer.pixelFormat = MTLPixelFormatBGRA8Unorm;
    return metalLayer;
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    _backingPropertiesCalled = YES;
}

@end

static void test_simd_types(void) {
    vector_float2 v2 = { 1.5f, 2.5f };
    vector_float4 v4 = simd_make_float4(1.0f, 2.0f, 3.0f, 4.0f);
    vector_uint2 u2 = simd_make_uint2(1920, 1080);

    ASSERT_TRUE(v2.x == 1.5f && v2.y == 2.5f);
    ASSERT_TRUE(v4.x == 1.0f && v4.y == 2.0f && v4.z == 3.0f && v4.w == 4.0f);
    ASSERT_EQ((int)u2.x, 1920);
    ASSERT_EQ((int)u2.y, 1080);
    ASSERT_EQ((int)sizeof(vector_float4), 16);
}

static void test_metal_unavailable_and_descriptors(void) {
    /* Metal honestly reports unavailable on Linux */
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    ASSERT_TRUE(dev == nil);

    /* Calling methods on nil device safely returns nil */
    NSError *err = nil;
    id<MTLLibrary> lib = [dev newDefaultLibrary];
    ASSERT_TRUE(lib == nil);

    MTLTextureDescriptor *texDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR16Unorm
                                                                                       width:512
                                                                                      height:1
                                                                                   mipmapped:NO];
    ASSERT_TRUE(texDesc != nil);
    ASSERT_EQ((int)texDesc.width, 512);
    ASSERT_EQ((int)texDesc.height, 1);
    ASSERT_EQ((int)texDesc.pixelFormat, (int)MTLPixelFormatR16Unorm);
    ASSERT_TRUE([dev newTextureWithDescriptor:texDesc] == nil);

    MTLRenderPipelineDescriptor *pipeDesc = [[MTLRenderPipelineDescriptor alloc] init];
    pipeDesc.label = @"TestPipeline";
    pipeDesc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
    pipeDesc.colorAttachments[0].blendingEnabled = YES;
    pipeDesc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
    pipeDesc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    ASSERT_EQ((int)pipeDesc.colorAttachments[0].pixelFormat, (int)MTLPixelFormatBGRA8Unorm);
    ASSERT_TRUE(pipeDesc.colorAttachments[0].isBlendingEnabled);
    ASSERT_TRUE([dev newRenderPipelineStateWithDescriptor:pipeDesc error:&err] == nil);

    MTLRenderPassDescriptor *passDesc = [MTLRenderPassDescriptor renderPassDescriptor];
    passDesc.colorAttachments[0].loadAction = MTLLoadActionClear;
    passDesc.colorAttachments[0].storeAction = MTLStoreActionStore;
    passDesc.colorAttachments[0].clearColor = MTLClearColorMake(0.1, 0.2, 0.3, 1.0);
    ASSERT_EQ((int)passDesc.colorAttachments[0].loadAction, (int)MTLLoadActionClear);
    ASSERT_TRUE(passDesc.colorAttachments[0].clearColor.alpha == 1.0);

    MTLRegion r1 = MTLRegionMake1D(0, 256);
    MTLRegion r2 = MTLRegionMake2D(0, 0, 64, 32);
    ASSERT_EQ((int)r1.size.width, 256);
    ASSERT_EQ((int)r2.size.height, 32);
}

static void test_quartzcore_and_metal_view(void) {
    CFTimeInterval t0 = CACurrentMediaTime();
    ASSERT_TRUE(t0 > 0.0);

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    ASSERT_TRUE([CATransaction disableActions]);
    [CATransaction setDisableActions:NO];
    [CATransaction commit];

    CALayer *root = [CALayer layer];
    CATextLayer *textLayer = [CATextLayer layer];
    textLayer.string = @"Spectrum";
    textLayer.alignmentMode = kCAAlignmentCenter;
    [root addSublayer:textLayer];
    ASSERT_EQ((int)[root.sublayers count], 1);
    ASSERT_TRUE(textLayer.superlayer == root);
    [textLayer removeFromSuperlayer];
    ASSERT_EQ((int)[root.sublayers count], 0);

    /* Test NSView + CAMetalLayer in a real GTK4 window under Xvfb */
    NSWindow *win = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 320, 200)
                                                styleMask:NSWindowStyleMaskTitled
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    TestMetalView *view = [[TestMetalView alloc] initWithFrame:NSMakeRect(0, 0, 320, 200)];
    view.wantsLayer = YES;
    ASSERT_TRUE(view.wantsLayer);
    ASSERT_TRUE([view.layer isKindOfClass:[CAMetalLayer class]]);

    CAMetalLayer *ml = (CAMetalLayer *)view.layer;
    ASSERT_TRUE(ml.device == nil);
    ASSERT_TRUE([ml nextDrawable] == nil);

    [view viewDidChangeBackingProperties];
    ASSERT_TRUE(view.backingPropertiesCalled);

    [win setContentView:view];
    [win makeKeyAndOrderFront:nil];
    pump_metal_events(5);
    [win close];
    pump_metal_events(5);
}

/* The copies of the descriptors and of a filter have values and attachments of their own */
static void test_descriptor_copies(void) {
    MTLTextureDescriptor *texture = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR16Unorm
                                                                                       width:512
                                                                                      height:2
                                                                                   mipmapped:NO];
    MTLTextureDescriptor *textureCopy = [texture copy];
    textureCopy.width = 7;
    ASSERT_EQ((int)texture.width, 512);
    ASSERT_EQ((int)textureCopy.height, 2);
    ASSERT_EQ((int)textureCopy.pixelFormat, (int)MTLPixelFormatR16Unorm);

    MTLRenderPipelineDescriptor *pipeline = [[MTLRenderPipelineDescriptor alloc] init];
    pipeline.label = @"one";
    pipeline.colorAttachments[1].pixelFormat = MTLPixelFormatBGRA8Unorm;
    pipeline.colorAttachments[1].blendingEnabled = YES;
    MTLRenderPipelineDescriptor *pipelineCopy = [pipeline copy];
    ASSERT_STR_EQ(pipelineCopy.label.UTF8String, "one");
    ASSERT_EQ((int)pipelineCopy.colorAttachments[1].pixelFormat, (int)MTLPixelFormatBGRA8Unorm);
    pipelineCopy.colorAttachments[1].blendingEnabled = NO;
    ASSERT_TRUE(pipeline.colorAttachments[1].isBlendingEnabled);

    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0.5, 0.0, 0.0, 1.0);
    MTLRenderPassDescriptor *passCopy = [pass copy];
    ASSERT_EQ((int)passCopy.colorAttachments[0].loadAction, (int)MTLLoadActionClear);
    ASSERT_TRUE(passCopy.colorAttachments[0].clearColor.red == 0.5);
    passCopy.colorAttachments[0].loadAction = MTLLoadActionLoad;
    ASSERT_EQ((int)pass.colorAttachments[0].loadAction, (int)MTLLoadActionClear);

    CIFilter<CIGaussianBlur> *blur = [CIFilter gaussianBlurFilter];
    blur.radius = 3;
    CIFilter<CIGaussianBlur> *blurCopy = [blur copy];
    ASSERT_TRUE(blurCopy.radius == 3);
    ASSERT_STR_EQ(blurCopy.name.UTF8String, "CIGaussianBlur");
    blurCopy.radius = 9;
    ASSERT_TRUE(blur.radius == 3);
}

void run_metal_tests(void) {
    printf("=== Metal / QuartzCore / simd Tests ===\n");
    RUN_TEST(test_simd_types);
    RUN_TEST(test_metal_unavailable_and_descriptors);
    RUN_TEST(test_descriptor_copies);
    RUN_TEST(test_quartzcore_and_metal_view);
}
