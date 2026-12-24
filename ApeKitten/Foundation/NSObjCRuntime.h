/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSOBJCRUNTIME_H
#define APEKITTEN_FOUNDATION_NSOBJCRUNTIME_H

#import <stddef.h>
#import <stdint.h>
#import <stdbool.h>
#import <stdlib.h>
#import <stdio.h>
#import <string.h>
#import <ctype.h>
#import <math.h>
#import <assert.h>
#import <objc/objc.h>

#ifndef NSInteger
typedef intptr_t NSInteger;
typedef uintptr_t NSUInteger;
#endif

#ifndef NSIntegerMax
#define NSIntegerMax INTPTR_MAX
#define NSIntegerMin INTPTR_MIN
#define NSUIntegerMax UINTPTR_MAX
#endif

static const NSInteger NSNotFound = INTPTR_MAX;

typedef struct _NSRange {
    NSUInteger location;
    NSUInteger length;
} NSRange;

typedef NSRange *NSRangePointer;

static inline NSRange NSMakeRange(NSUInteger loc, NSUInteger len) {
    NSRange r = { loc, len };
    return r;
}

static inline NSUInteger NSMaxRange(NSRange range) {
    return range.location + range.length;
}

static inline BOOL NSLocationInRange(NSUInteger loc, NSRange range) {
    return loc >= range.location && loc - range.location < range.length;
}

static inline BOOL NSEqualRanges(NSRange a, NSRange b) {
    return a.location == b.location && a.length == b.length;
}

#ifndef NS_ENUM
#define NS_ENUM(_type, _name) enum _name : _type _name; enum __attribute__((enum_extensibility(open))) _name : _type
#endif

#ifndef NS_CLOSED_ENUM
#define NS_CLOSED_ENUM(_type, _name) enum _name : _type _name; enum __attribute__((enum_extensibility(closed))) _name : _type
#endif

#ifndef NS_OPTIONS
#define NS_OPTIONS(_type, _name) enum _name : _type _name; enum __attribute__((flag_enum, enum_extensibility(open))) _name : _type
#endif

/* The CoreFoundation forms of the macros, for the C APIs (CoreGraphics) */
#ifndef CF_ENUM
#define CF_ENUM(_type, _name) enum _name : _type _name; enum __attribute__((enum_extensibility(open))) _name : _type
#endif

#ifndef CF_OPTIONS
#define CF_OPTIONS(_type, _name) enum _name : _type _name; enum __attribute__((flag_enum, enum_extensibility(open))) _name : _type
#endif

#ifndef CF_ASSUME_NONNULL_BEGIN
#define CF_ASSUME_NONNULL_BEGIN _Pragma("clang assume_nonnull begin")
#define CF_ASSUME_NONNULL_END _Pragma("clang assume_nonnull end")
#endif

/* Between the two, functions follow the naming rules of CoreFoundation (Create: the caller releases) */
#ifndef CF_IMPLICIT_BRIDGING_ENABLED
#define CF_IMPLICIT_BRIDGING_ENABLED _Pragma("clang arc_cf_code_audited begin")
#define CF_IMPLICIT_BRIDGING_DISABLED _Pragma("clang arc_cf_code_audited end")
#endif

#ifndef CF_BRIDGED_TYPE
#define CF_BRIDGED_TYPE(T) __attribute__((objc_bridge(T)))
#endif

#ifndef CF_RELEASES_ARGUMENT
#define CF_RELEASES_ARGUMENT __attribute__((cf_consumed))
#endif

#ifndef NS_TYPED_ENUM
#define NS_TYPED_ENUM __attribute__((swift_wrapper(enum)))
#endif

#ifndef NS_TYPED_EXTENSIBLE_ENUM
#define NS_TYPED_EXTENSIBLE_ENUM __attribute__((swift_wrapper(struct)))
#endif

#ifndef NS_SWIFT_NAME
#define NS_SWIFT_NAME(_name) __attribute__((swift_name(#_name)))
#endif

#ifndef NS_REFINED_FOR_SWIFT
#define NS_REFINED_FOR_SWIFT __attribute__((swift_private))
#endif

#ifndef NS_SWIFT_UNAVAILABLE
#define NS_SWIFT_UNAVAILABLE(_msg) __attribute__((availability(swift, unavailable, message=_msg)))
#endif

#ifndef NS_SWIFT_NOTHROW
#define NS_SWIFT_NOTHROW __attribute__((swift_error(none)))
#endif

#ifndef NS_ERROR_ENUM
#define NS_ERROR_ENUM(_domain, _name) NS_ENUM(NSInteger, _name)
#endif

#ifndef NS_ROOT_CLASS
#if __has_attribute(objc_root_class)
#define NS_ROOT_CLASS __attribute__((objc_root_class))
#else
#define NS_ROOT_CLASS
#endif
#endif

#ifndef NS_UNAVAILABLE
#define NS_UNAVAILABLE __attribute__((unavailable))
#endif

#ifndef NS_DESIGNATED_INITIALIZER
#define NS_DESIGNATED_INITIALIZER __attribute__((objc_designated_initializer))
#endif

/* The method returns a pointer into the object: ARC keeps the object until the autorelease pool is drained, also a
   temporary one which nothing refers to any more. Optimized code reads freed memory without it. */
#ifndef NS_RETURNS_INNER_POINTER
#define NS_RETURNS_INNER_POINTER __attribute__((objc_returns_inner_pointer))
#endif

#ifndef NS_REQUIRES_SUPER
#define NS_REQUIRES_SUPER
#endif

#ifndef NS_REQUIRES_NIL_TERMINATION
#define NS_REQUIRES_NIL_TERMINATION __attribute__((sentinel(0, 1)))
#endif

#ifndef NS_ASSUME_NONNULL_BEGIN
#define NS_ASSUME_NONNULL_BEGIN _Pragma("clang assume_nonnull begin")
#endif

#ifndef NS_ASSUME_NONNULL_END
#define NS_ASSUME_NONNULL_END _Pragma("clang assume_nonnull end")
#endif

#ifndef FOUNDATION_EXTERN
#define FOUNDATION_EXTERN extern
#endif

#ifndef FOUNDATION_EXPORT
#define FOUNDATION_EXPORT extern
#endif

#ifndef APPKIT_EXTERN
#define APPKIT_EXTERN extern
#endif

#ifndef IBOutlet
#define IBOutlet
#endif

#ifndef IBAction
#define IBAction void
#endif

#ifndef __unused
#define __unused __attribute__((__unused__))
#endif

#define kCFBooleanTrue (@YES)
#define kCFBooleanFalse (@NO)

NS_ASSUME_NONNULL_BEGIN

typedef NS_CLOSED_ENUM(NSInteger, NSComparisonResult) {
    NSOrderedAscending = -1,
    NSOrderedSame = 0,
    NSOrderedDescending = 1
} NS_SWIFT_NAME(ComparisonResult);

typedef NSComparisonResult (^NSComparator)(id obj1, id obj2);

typedef NS_OPTIONS(NSUInteger, NSEnumerationOptions) {
    NSEnumerationConcurrent = (1UL << 0),
    NSEnumerationReverse = (1UL << 1)
};

typedef unsigned short unichar;
typedef double NSTimeInterval;
typedef uint32_t uint32;

typedef const void *CFTypeRef;
typedef const void *CFBooleanRef;
typedef double CFTimeInterval;
/* Toll-free bridged with NSString */
typedef const struct CF_BRIDGED_TYPE(NSString) __CFString *CFStringRef;

static inline CFTypeRef _Nullable CFBridgingRetain(id _Nullable X) {
    return (__bridge_retained CFTypeRef)X;
}

static inline id _Nullable CFBridgingRelease(CFTypeRef _Nullable X) {
    return (__bridge_transfer id)X;
}

@class NSString;

void NSLog(NSString *format, ...);
Class _Nullable NSClassFromString(NSString *aClassName);
NSString *NSStringFromClass(Class aClass);
SEL NSSelectorFromString(NSString *aSelectorName);
NSString *NSStringFromSelector(SEL aSelector);

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSOBJCRUNTIME_H */
