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

static inline NSRange NSMakeRange(NSUInteger loc, NSUInteger len) {
    NSRange r = { loc, len };
    return r;
}

typedef enum {
    NSOrderedAscending = -1,
    NSOrderedSame = 0,
    NSOrderedDescending = 1
} NSComparisonResult;

typedef NSComparisonResult (^NSComparator)(id obj1, id obj2);

#ifndef NS_ENUM
#define NS_ENUM(_type, _name) enum _name : _type _name; enum _name : _type
#endif

#ifndef NS_OPTIONS
#define NS_OPTIONS(_type, _name) enum _name : _type _name; enum _name : _type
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
#define NS_DESIGNATED_INITIALIZER
#endif

#ifndef NS_REQUIRES_SUPER
#define NS_REQUIRES_SUPER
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

typedef unsigned short unichar;
typedef uint32_t uint32;

typedef const void *CFTypeRef;
typedef const void *CFBooleanRef;
typedef double CFTimeInterval;

#define kCFBooleanTrue (@YES)
#define kCFBooleanFalse (@NO)

static inline CFTypeRef CFBridgingRetain(id X) {
    return (__bridge_retained CFTypeRef)X;
}

static inline id CFBridgingRelease(CFTypeRef X) {
    return (__bridge_transfer id)X;
}

@class NSString;

void NSLog(NSString *format, ...);
Class NSClassFromString(NSString *aClassName);
NSString *NSStringFromClass(Class aClass);
SEL NSSelectorFromString(NSString *aSelectorName);
NSString *NSStringFromSelector(SEL aSelector);

#endif /* APEKITTEN_FOUNDATION_NSOBJCRUNTIME_H */
