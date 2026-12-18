/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <math.h>

@interface SineWaveView : NSView
@property (nonatomic, assign) double amplitude;
@property (nonatomic, assign) double frequency;
@end

@implementation SineWaveView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _amplitude = 50.0;
        _frequency = 100.0;
    }
    return self;
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(NSViewNoIntrinsicMetric, 100.0);
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;

    NSGraphicsContext *context = [NSGraphicsContext currentContext];
    [context saveGraphicsState];

    NSRect bounds = self.bounds;

    [[NSColor colorWithRed:0.10 green:0.11 blue:0.14 alpha:1.0] setFill];
    [NSBezierPath fillRect:bounds];

    CGFloat width = bounds.size.width;
    CGFloat height = bounds.size.height;
    CGFloat midY = height * 0.5;

    // Center axis line
    NSBezierPath *axis = [NSBezierPath bezierPath];
    axis.lineWidth = 1.0;
    [axis moveToPoint:NSMakePoint(0.0, midY)];
    [axis lineToPoint:NSMakePoint(width, midY)];
    [[NSColor colorWithRed:0.25 green:0.28 blue:0.34 alpha:1.0] setStroke];
    [axis stroke];

    // Sine wave curve
    if (width > 1.0 && height > 1.0) {
        CGFloat maxAmplitudePx = (height * 0.5) - 6.0;
        CGFloat amplitudePx = (CGFloat)(self.amplitude / 100.0) * maxAmplitudePx;
        double cycles = self.frequency / 20.0;

        NSBezierPath *wave = [NSBezierPath bezierPath];
        wave.lineWidth = 2.0;

        NSInteger steps = (NSInteger)width;
        for (NSInteger i = 0; i <= steps; i++) {
            CGFloat x = (CGFloat)i;
            double phase = ((double)x / (double)width) * cycles * 2.0 * M_PI;
            CGFloat y = midY + amplitudePx * (CGFloat)sin(phase);
            NSPoint pt = NSMakePoint(x, y);
            if (i == 0) {
                [wave moveToPoint:pt];
            } else {
                [wave lineToPoint:pt];
            }
        }

        [[NSColor colorWithRed:0.25 green:0.78 blue:1.0 alpha:1.0] setStroke];
        [wave stroke];
    }

    [context restoreGraphicsState];
}

@end

@interface AppDelegate : NSObject <NSApplicationDelegate>
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) NSSlider *amplitudeSlider;
@property (nonatomic, strong) NSSlider *frequencySlider;
@property (nonatomic, strong) SineWaveView *sineWaveView;
@end

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;

    NSRect frame = NSMakeRect(0.0, 0.0, 480.0, 200.0);
    NSWindowStyleMask style = NSWindowStyleMaskTitled |
                              NSWindowStyleMaskClosable |
                              NSWindowStyleMaskMiniaturizable |
                              NSWindowStyleMaskResizable;

    self.window = [[NSWindow alloc] initWithContentRect:frame
                                              styleMask:style
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    self.window.title = @"Sine Wave";

    self.amplitudeSlider = [[NSSlider alloc] initWithFrame:NSZeroRect];
    self.amplitudeSlider.minValue = 0.0;
    self.amplitudeSlider.maxValue = 100.0;
    self.amplitudeSlider.doubleValue = 50.0;
    self.amplitudeSlider.continuous = YES;
    self.amplitudeSlider.target = self;
    self.amplitudeSlider.action = @selector(amplitudeChanged:);

    self.frequencySlider = [[NSSlider alloc] initWithFrame:NSZeroRect];
    self.frequencySlider.minValue = 10.0;
    self.frequencySlider.maxValue = 1000.0;
    self.frequencySlider.doubleValue = 100.0;
    self.frequencySlider.continuous = YES;
    self.frequencySlider.target = self;
    self.frequencySlider.action = @selector(frequencyChanged:);

    self.sineWaveView = [[SineWaveView alloc] initWithFrame:NSMakeRect(0.0, 0.0, 448.0, 100.0)];
    self.sineWaveView.amplitude = self.amplitudeSlider.doubleValue;
    self.sineWaveView.frequency = self.frequencySlider.doubleValue;
    self.sineWaveView.translatesAutoresizingMaskIntoConstraints = NO;
    [[self.sineWaveView.heightAnchor constraintEqualToConstant:100.0] setActive:YES];

    NSStackView *stackView = [[NSStackView alloc] initWithFrame:frame];
    stackView.orientation = NSUserInterfaceLayoutOrientationVertical;
    stackView.spacing = 12.0;
    stackView.edgeInsets = NSEdgeInsetsMake(16.0, 16.0, 16.0, 16.0);
    [stackView addArrangedSubview:self.amplitudeSlider];
    [stackView addArrangedSubview:self.frequencySlider];
    [stackView addArrangedSubview:self.sineWaveView];

    self.window.contentView = stackView;
    [self.window center];
    [self.window makeKeyAndOrderFront:nil];

    [NSApp activateIgnoringOtherApps:YES];
}

- (void)amplitudeChanged:(NSSlider *)sender {
    self.sineWaveView.amplitude = sender.doubleValue;
    [self.sineWaveView setNeedsDisplay:YES];
}

- (void)frequencyChanged:(NSSlider *)sender {
    self.sineWaveView.frequency = sender.doubleValue;
    [self.sineWaveView setNeedsDisplay:YES];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}

@end

int main(int argc, const char *argv[]) {
    (void)argc;
    (void)argv;

    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];

        AppDelegate *delegate = [[AppDelegate alloc] init];
        app.delegate = delegate;

        [app run];
    }

    return 0;
}
