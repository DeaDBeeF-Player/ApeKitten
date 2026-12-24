/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * Suite "copying" (GTK and Windows): which classes can be copied, the copies of immutable objects, of a program's own
 * classes, of blocks and classes, and the equality of colours, as AppKit has it (probed on macOS). What the copies of
 * the Foundation collections hold is in test_foundation_copy.m.
 */

#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "test_harness.h"
#ifndef _WIN32
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>
#endif

/* Equal both ways, with the same hash */
static BOOL colors_equal(NSColor *a, NSColor *b) {
    return [a isEqual:b] && [b isEqual:a] && a.hash == b.hash;
}

static BOOL colors_differ(NSColor *a, NSColor *b) {
    return ![a isEqual:b] && ![b isEqual:a];
}

static NSColor *rgb(CGFloat r, CGFloat alpha) {
    return [NSColor colorWithRed:r green:0.3 blue:0.4 alpha:alpha];
}

static void test_color_equality_of_components(void) {
    ASSERT_TRUE(rgb(0.2, 1) != rgb(0.2, 1));
    ASSERT_TRUE(colors_equal(rgb(0.2, 1), rgb(0.2, 1)));
    ASSERT_TRUE(colors_differ(rgb(0.2, 1), rgb(0.2, 0.5)));
    ASSERT_TRUE(colors_differ(rgb(0.2, 1), rgb(0.201, 1)));
    /* the components are compared as floats */
    ASSERT_TRUE(colors_equal(rgb(0.2, 1), rgb(0.2 + 1e-9, 1)));
    ASSERT_TRUE(colors_differ(rgb(0.2, 1), rgb(0.2 + 1e-5, 1)));
    ASSERT_TRUE(colors_equal(rgb(-0.0, 1), rgb(0.0, 1)));
    ASSERT_TRUE(colors_differ(rgb(NAN, 1), rgb(NAN, 1)));
    ASSERT_TRUE(![rgb(0.2, 1) isEqual:nil]);
    ASSERT_TRUE(![rgb(0.2, 1) isEqual:@"x"]);

    CGFloat red[] = { 1, 0, 0, 1 };
    NSColor *c = [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1];
    ASSERT_TRUE(colors_equal(c, [NSColor colorWithRed:1 green:0 blue:0 alpha:1]));
    ASSERT_TRUE(colors_equal(c, [NSColor colorWithColorSpace:NSColorSpace.sRGBColorSpace components:red count:4]));
    ASSERT_TRUE(colors_equal(c, [NSColor colorWithHue:0 saturation:1 brightness:1 alpha:1]));
    ASSERT_TRUE(colors_equal(c, NSColor.redColor));
    ASSERT_TRUE([@[ rgb(0.1, 1), c ] containsObject:NSColor.redColor]);
    ASSERT_EQ(([NSSet setWithArray:@[ c, NSColor.redColor, NSColor.blueColor ]].count), 2);
}

/* The same components in another colour space are another colour, until they are converted */
static void test_color_equality_of_color_spaces(void) {
    NSColorSpace *space = NSColorSpace.sRGBColorSpace;
    NSColor *white = [NSColor colorWithSRGBRed:1 green:1 blue:1 alpha:1];
    ASSERT_TRUE(colors_equal(NSColor.whiteColor, [NSColor colorWithWhite:1 alpha:1]));
    ASSERT_TRUE(colors_differ(NSColor.whiteColor, white));
    ASSERT_TRUE(colors_equal([NSColor.whiteColor colorUsingColorSpace:space], white));
    ASSERT_TRUE(colors_equal(NSColor.grayColor, [NSColor colorWithWhite:0.5 alpha:1]));
    ASSERT_TRUE(colors_equal(NSColor.lightGrayColor, [NSColor colorWithWhite:2.0 / 3.0 alpha:1]));
    ASSERT_TRUE(colors_equal(NSColor.darkGrayColor, [NSColor colorWithWhite:1.0 / 3.0 alpha:1]));
    ASSERT_TRUE(colors_differ(NSColor.grayColor, [NSColor colorWithRed:0.5 green:0.5 blue:0.5 alpha:1]));
    ASSERT_TRUE(colors_equal(NSColor.clearColor, [NSColor colorWithWhite:0 alpha:0]));
    ASSERT_TRUE(colors_differ(NSColor.clearColor, [NSColor colorWithRed:0 green:0 blue:0 alpha:0]));

    NSColor *device = [NSColor colorWithDeviceRed:1 green:0 blue:0 alpha:1];
    ASSERT_TRUE(colors_equal(device, [NSColor colorWithDeviceRed:1 green:0 blue:0 alpha:1]));
    ASSERT_TRUE(colors_differ(device, NSColor.redColor));
    ASSERT_TRUE(colors_equal([device colorUsingColorSpace:space], NSColor.redColor));

    /* another alpha keeps the space */
    ASSERT_TRUE(colors_equal([NSColor.whiteColor colorWithAlphaComponent:0.5], [NSColor colorWithWhite:1 alpha:0.5]));
    ASSERT_TRUE(colors_equal([device colorWithAlphaComponent:0.5], [NSColor colorWithDeviceRed:1 green:0 blue:0 alpha:0.5]));
}

static NSColor *color_named(NSString *name) {
    SEL sel = NSSelectorFromString(name);
    IMP imp = class_getMethodImplementation(object_getClass([NSColor class]), sel);
    return ((NSColor *(*)(id, SEL))(void (*)(void))imp)([NSColor class], sel);
}

/* A semantic colour is equal to itself, not to the colour which it has at the moment */
static void test_color_equality_of_semantic_colors(void) {
    NSColorSpace *space = NSColorSpace.sRGBColorSpace;
    ASSERT_TRUE(colors_equal(NSColor.labelColor, NSColor.labelColor));
    ASSERT_TRUE(colors_equal(NSColor.systemRedColor, NSColor.systemRedColor));
    ASSERT_TRUE(colors_differ(NSColor.labelColor, NSColor.secondaryLabelColor));
    /* some of these look alike, but each is a colour of its own, and the same object every time */
    NSArray<NSString *> *names = @[
        @"labelColor", @"secondaryLabelColor", @"tertiaryLabelColor", @"quaternaryLabelColor", @"textColor",
        @"controlTextColor", @"headerTextColor", @"selectedTextColor", @"unemphasizedSelectedTextColor",
        @"placeholderTextColor", @"alternateSelectedControlTextColor", @"controlAccentColor",
        @"selectedContentBackgroundColor", @"alternateSelectedControlColor", @"selectedControlColor",
        @"selectedTextBackgroundColor", @"unemphasizedSelectedTextBackgroundColor",
        @"unemphasizedSelectedContentBackgroundColor", @"secondarySelectedControlColor", @"textBackgroundColor",
        @"controlBackgroundColor", @"windowBackgroundColor", @"separatorColor", @"gridColor"
    ];
    int alike = 0;
    for (NSString *name in names) {
        NSColor *color = color_named(name);
        ASSERT_TRUE(color != nil && color == color_named(name));
        for (NSString *other in names) {
            if (other == name || colors_differ(color, color_named(other))) continue;
            fprintf(stderr, "  %s is %s\n", name.UTF8String, other.UTF8String);
            alike++;
        }
    }
    ASSERT_EQ(alike, 0);
    NSColor *now = [NSColor.systemRedColor colorUsingColorSpace:space];
    ASSERT_DOUBLE_EQ(now.greenComponent, NSColor.systemRedColor.greenComponent, 1e-9);
    ASSERT_TRUE(colors_differ(NSColor.systemRedColor, now));
    ASSERT_TRUE(colors_equal([NSColor.systemRedColor colorUsingColorSpace:space], now));
    ASSERT_TRUE(colors_differ([NSColor.systemRedColor colorWithAlphaComponent:1], NSColor.systemRedColor));
    ASSERT_TRUE(colors_equal([NSColor.systemRedColor colorWithAlphaComponent:0.5],
                             [NSColor.systemRedColor colorWithAlphaComponent:0.5]));
}

/* Text runs of equal colours are one run */
static void test_color_equality_merges_text_runs(void) {
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:@"ab"];
    [s addAttribute:NSForegroundColorAttributeName value:rgb(0.2, 1) range:NSMakeRange(0, 1)];
    [s addAttribute:NSForegroundColorAttributeName value:rgb(0.2, 1) range:NSMakeRange(1, 1)];
    NSRange range = NSMakeRange(0, 0);
    [s attribute:NSForegroundColorAttributeName atIndex:0 longestEffectiveRange:&range inRange:NSMakeRange(0, 2)];
    ASSERT_EQ(range.length, 2);
    NSAttributedString *same = [[NSAttributedString alloc] initWithString:@"ab"
                                                               attributes:@{ NSForegroundColorAttributeName : rgb(0.2, 1) }];
    ASSERT_TRUE([same isEqual:s]);
}

/* --- What can be copied --- */

/* The classes of the list which do not answer as wanted */
static NSString *classes_unlike(NSArray<NSString *> *names, SEL selector, Protocol *protocol, BOOL wanted) {
    NSMutableString *wrong = [NSMutableString string];
    for (NSString *name in names) {
        Class cls = NSClassFromString(name);
        if (!cls || class_respondsToSelector(cls, selector) != wanted ||
            (protocol && [cls conformsToProtocol:protocol] != wanted)) [wrong appendFormat:@"%@ ", name];
    }
    return wrong;
}

/* NSObject has copy, but a class has to bring copyWithZone: */
static void test_copyable_classes(void) {
    NSArray *copyable = @[
        @"NSString", @"NSMutableString", @"NSArray", @"NSMutableArray", @"NSDictionary", @"NSMutableDictionary", @"NSSet",
        @"NSMutableSet", @"NSCountedSet", @"NSOrderedSet", @"NSMutableOrderedSet", @"NSIndexSet", @"NSMutableIndexSet",
        @"NSIndexPath", @"NSData", @"NSMutableData", @"NSDate", @"NSValue", @"NSNumber", @"NSNull", @"NSError", @"NSURL",
        @"NSURLRequest", @"NSMutableURLRequest", @"NSURLResponse", @"NSHTTPURLResponse", @"NSURLSession",
        @"NSURLSessionDataTask", @"NSCharacterSet", @"NSMutableCharacterSet", @"NSSortDescriptor", @"NSNotification",
        @"NSParagraphStyle", @"NSMutableParagraphStyle", @"NSAttributedString", @"NSMutableAttributedString",
        @"NSHashTable", @"NSMapTable", @"NSPointerArray", @"NSFormatter", @"NSNumberFormatter", @"NSScanner",
        @"NSColor", @"NSFont", @"NSFontDescriptor", @"NSGradient", @"NSImage", @"NSBitmapImageRep", @"NSBezierPath",
        @"NSAffineTransform", @"NSEvent", @"NSMenu", @"NSMenuItem", @"NSToolbarItem", @"NSTrackingArea", @"NSLayoutAnchor",
        @"NSCell", @"NSActionCell", @"NSTextFieldCell", @"NSSearchFieldCell",
    ];
    NSString *wrong = classes_unlike(copyable, @selector(copyWithZone:), @protocol(NSCopying), YES);
    ASSERT_STR_EQ(wrong.UTF8String, "");

    NSArray *not = @[
        @"NSObject", @"NSView", @"NSWindow", @"NSToolbar", @"NSTableColumn", @"NSAlert", @"NSBundle", @"NSCache",
        @"NSColorSpace", @"NSCursor", @"NSScreen", @"NSLayoutConstraint", @"NSPasteboardItem", @"NSUndoManager",
        @"NSUserDefaults", @"NSFileManager", @"NSTimer", @"CALayer",
    ];
    wrong = classes_unlike(not, @selector(copyWithZone:), @protocol(NSCopying), NO);
    ASSERT_STR_EQ(wrong.UTF8String, "");
    ASSERT_TRUE(class_respondsToSelector([NSObject class], @selector(copy)));
}

static void test_mutable_copyable_classes(void) {
    NSArray *mutable = @[
        @"NSString", @"NSArray", @"NSDictionary", @"NSSet", @"NSCountedSet", @"NSOrderedSet", @"NSIndexSet", @"NSData",
        @"NSURLRequest", @"NSCharacterSet", @"NSParagraphStyle", @"NSAttributedString",
    ];
    NSString *wrong = classes_unlike(mutable, @selector(mutableCopyWithZone:), @protocol(NSMutableCopying), YES);
    ASSERT_STR_EQ(wrong.UTF8String, "");
    wrong = classes_unlike(@[ @"NSHashTable", @"NSMapTable" ], @selector(mutableCopyWithZone:), nil, YES);
    ASSERT_STR_EQ(wrong.UTF8String, "");
    NSArray *not = @[
        @"NSObject", @"NSURL", @"NSNumber", @"NSNull", @"NSDate", @"NSError", @"NSPointerArray", @"NSColor", @"NSFont", @"NSImage",
    ];
    wrong = classes_unlike(not, @selector(mutableCopyWithZone:), @protocol(NSMutableCopying), NO);
    ASSERT_STR_EQ(wrong.UTF8String, "");
}

/* An immutable object is its own copy, whichever way it is copied */
static void test_immutable_objects_are_their_own_copy(void) {
    NSArray *objects = @[
        NSNull.null, @1.5, @YES, [NSValue valueWithRange:NSMakeRange(1, 2)], [NSURL URLWithString:@"http://localhost/a"],
        [NSURL fileURLWithPath:@"/tmp/a"], [NSError errorWithDomain:@"d" code:1 userInfo:nil],
        [NSDate dateWithTimeIntervalSince1970:1], [NSSortDescriptor sortDescriptorWithKey:@"a" ascending:YES],
        [NSNotification notificationWithName:@"n" object:nil], rgb(0.2, 1), NSColor.labelColor, NSColor.whiteColor,
        [NSFont systemFontOfSize:12], [NSFont systemFontOfSize:12].fontDescriptor,
        [[NSGradient alloc] initWithStartingColor:NSColor.redColor endingColor:NSColor.blueColor],
        [[NSView alloc] initWithFrame:NSZeroRect].leadingAnchor,
    ];
    for (id object in objects) {
        ASSERT_TRUE([object copy] == object);
        ASSERT_TRUE([object copyWithZone:nil] == object);
    }
    /* each of them can be the key of a dictionary */
    NSMutableDictionary *dictionary = [NSMutableDictionary dictionary];
    for (id object in objects) dictionary[object] = @"x";
    for (id object in objects) ASSERT_TRUE(dictionary[object] != nil);
    ASSERT_EQ([[NSArray alloc] initWithArray:objects copyItems:YES].count, objects.count);
}

static void test_tracking_area_copy(void) {
    NSObject *owner = [[NSObject alloc] init];
    NSTrackingArea *area = [[NSTrackingArea alloc] initWithRect:NSMakeRect(1, 2, 3, 4)
                                                        options:NSTrackingMouseMoved | NSTrackingActiveAlways
                                                          owner:owner
                                                       userInfo:@{ @"k" : @"v" }];
    NSTrackingArea *copy = [area copy];
    ASSERT_TRUE(copy != area && copy.owner == owner && copy.options == area.options);
    ASSERT_TRUE(NSEqualRects(copy.rect, area.rect));
    ASSERT_TRUE([copy.userInfo isEqual:area.userInfo]);
}

/* The string of a text layer is copied, and an object which cannot be copied is taken as it is */
static void test_text_layer_string_copy(void) {
    CATextLayer *layer = [CATextLayer layer];
    NSMutableString *text = [NSMutableString stringWithString:@"a"];
    layer.string = text;
    [text appendString:@"b"];
    ASSERT_TRUE([layer.string isEqual:@"a"]);
    NSObject *object = [[NSObject alloc] init];
    layer.string = object;
    ASSERT_TRUE(layer.string == object);
    layer.string = nil;
    ASSERT_TRUE(layer.string == nil);
}

/* A class of a program with copyWithZone: only, as programs write it */
@interface CopyingThing : NSObject <NSCopying, NSMutableCopying>
@property (nonatomic) NSInteger value;
@property (nonatomic) NSInteger generation;
@end

@implementation CopyingThing
- (id)copyWithZone:(NSZone *)zone {
    CopyingThing *copy = [[[self class] allocWithZone:zone] init];
    copy.value = _value;
    copy.generation = _generation + 1;
    return copy;
}
- (id)mutableCopyWithZone:(NSZone *)zone {
    CopyingThing *copy = [self copyWithZone:zone];
    copy.generation = 100;
    return copy;
}
- (BOOL)isEqual:(id)other {
    return [other isKindOfClass:[CopyingThing class]] && ((CopyingThing *)other).value == _value;
}
- (NSUInteger)hash {
    return (NSUInteger)_value;
}
@end

@interface CopyingHolder : NSObject
@property (nonatomic, copy) CopyingThing *thing;
@property (copy) CopyingThing *atomicThing;
@property (nonatomic, copy) NSColor *color;
@property (nonatomic, copy) void (^block)(void);
@end

@implementation CopyingHolder
@end

static void test_copy_with_zone_of_a_program(void) {
    CopyingThing *thing = [[CopyingThing alloc] init];
    thing.value = 7;
    CopyingThing *copy = [thing copy];
    ASSERT_TRUE(copy != thing);
    ASSERT_EQ(copy.value, 7);
    ASSERT_EQ(copy.generation, 1);
    ASSERT_EQ(((CopyingThing *)[thing mutableCopy]).generation, 100);

    CopyingHolder *holder = [[CopyingHolder alloc] init];
    holder.thing = thing;
    holder.atomicThing = thing;
    ASSERT_EQ(holder.thing.generation, 1);
    ASSERT_EQ(holder.atomicThing.generation, 1);
    NSColor *color = rgb(0.2, 1);
    holder.color = color;
    ASSERT_TRUE(holder.color == color);
    holder.color = nil;
    ASSERT_TRUE(holder.color == nil);

    NSDictionary *dictionary = @{ thing : @"x" };
    ASSERT_EQ(((CopyingThing *)dictionary.allKeys[0]).generation, 1);
    ASSERT_TRUE([dictionary[thing] isEqual:@"x"]);
    NSArray<CopyingThing *> *items = [[NSArray alloc] initWithArray:@[ thing ] copyItems:YES];
    ASSERT_EQ(items[0].generation, 1);
}

static void test_copy_of_blocks_and_classes(void) {
    __block int calls = 0;
    void (^block)(void) = ^{ calls++; };
    CopyingHolder *holder = [[CopyingHolder alloc] init];
    holder.block = block;
    holder.block();
    void (^copy)(void) = [(id)block copy];
    copy();
    copy = [(id)block copyWithZone:nil];
    copy();
    ASSERT_EQ(calls, 3);

    /* a class is its own copy, so it can be a key */
    ASSERT_TRUE([(id)[NSView class] copy] == (id)[NSView class]);
    NSMutableDictionary *dictionary = [NSMutableDictionary dictionary];
    [dictionary setObject:@"view" forKey:(id<NSCopying>)(id)[NSView class]];
    ASSERT_TRUE([[dictionary objectForKey:(id)[NSView class]] isEqual:@"view"]);
}

#ifndef _WIN32
/* Whether the block ends the program (in a process of its own) with an abort */
static BOOL aborts(void (^block)(void)) {
    fflush(NULL);
    pid_t child = fork();
    if (child == 0) {
        fclose(stderr);
        block();
        _exit(0);
    }
    int status = 0;
    return child > 0 && waitpid(child, &status, 0) == child && WIFSIGNALED(status) && WTERMSIG(status) == SIGABRT;
}

/* An unrecognized selector, as on macOS (an exception there) */
static void test_copy_of_an_uncopyable_object(void) {
    NSObject *object = [[NSObject alloc] init];
    ASSERT_TRUE(aborts(^{ (void)[object copy]; }));
    ASSERT_TRUE(aborts(^{ (void)[object mutableCopy]; }));
    ASSERT_TRUE(aborts(^{ (void)[NSColor.redColor mutableCopy]; }));
    ASSERT_TRUE(aborts(^{ (void)@{ (id)object : @1 }; }));
    ASSERT_TRUE(!aborts(^{ (void)[NSColor.redColor copy]; }));
}

/* A tracking area needs a type and an option which says when it is active (NSInvalidArgumentException on macOS; the
   results are measured there). An area made with -init has neither, and cannot be copied. */
static void test_tracking_area_options(void) {
    const struct { NSUInteger options; BOOL ends; } areas[] = {
        { 0, YES },
        { NSTrackingInVisibleRect | NSTrackingAssumeInside | NSTrackingEnabledDuringMouseDrag, YES },
        { NSTrackingActiveAlways, YES },
        { NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect, YES },
        { NSTrackingMouseEnteredAndExited, YES },
        { NSTrackingMouseMoved | NSTrackingInVisibleRect, YES },
        { NSTrackingCursorUpdate | NSTrackingEnabledDuringMouseDrag, YES },
        { NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways, NO },
        { NSTrackingMouseMoved | NSTrackingActiveInKeyWindow, NO },
        { NSTrackingCursorUpdate | NSTrackingActiveInActiveApp, NO },
        { NSTrackingCursorUpdate | NSTrackingActiveAlways, NO },
        { NSTrackingMouseMoved | NSTrackingActiveWhenFirstResponder, NO },
        { NSTrackingMouseMoved | NSTrackingActiveInKeyWindow | NSTrackingActiveInActiveApp, NO },
        { 0x08 | NSTrackingActiveAlways, NO },
        { 0x08, YES },
    };
    for (size_t i = 0; i < sizeof(areas) / sizeof(areas[0]); i++) {
        NSTrackingAreaOptions options = areas[i].options;
        BOOL ended = aborts(^{
            (void)[[NSTrackingArea alloc] initWithRect:NSMakeRect(0, 0, 9, 9) options:options owner:nil userInfo:nil];
        });
        ASSERT_EQ(ended, areas[i].ends);
    }
    NSTrackingArea *empty = [[NSTrackingArea alloc] init];
    ASSERT_EQ(empty.options, 0);
    ASSERT_TRUE(aborts(^{ (void)[empty copy]; }));
}
#endif

void run_copying_tests(void) {
    RUN_TEST(test_copyable_classes);
    RUN_TEST(test_mutable_copyable_classes);
    RUN_TEST(test_immutable_objects_are_their_own_copy);
    RUN_TEST(test_tracking_area_copy);
    RUN_TEST(test_text_layer_string_copy);
    RUN_TEST(test_copy_with_zone_of_a_program);
    RUN_TEST(test_copy_of_blocks_and_classes);
#ifndef _WIN32
    RUN_TEST(test_copy_of_an_uncopyable_object);
    RUN_TEST(test_tracking_area_options);
#endif
    RUN_TEST(test_color_equality_of_components);
    RUN_TEST(test_color_equality_of_color_spaces);
    RUN_TEST(test_color_equality_of_semantic_colors);
    RUN_TEST(test_color_equality_merges_text_runs);
}
