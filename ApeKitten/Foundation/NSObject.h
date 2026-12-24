/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSOBJECT_H
#define APEKITTEN_FOUNDATION_NSOBJECT_H

#import <Foundation/NSObjCRuntime.h>

NS_ASSUME_NONNULL_BEGIN

typedef struct {
    unsigned long state;
    id __unsafe_unretained _Nullable * _Nullable itemsPtr;
    unsigned long * _Nullable mutationsPtr;
    unsigned long extra[5];
} NSFastEnumerationState;

@protocol NSFastEnumeration
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state
                                  objects:(id __unsafe_unretained _Nullable [_Nonnull])buffer
                                    count:(NSUInteger)len;
@end

/* There are no zones: the argument is always ignored */
typedef struct _NSZone NSZone;

/* What -copy and -mutableCopy of NSObject call: a class whose objects can be copied implements copyWithZone: (and
   mutableCopyWithZone:, when it has a mutable kind), an immutable one returns the object itself */
@protocol NSCopying
- (id)copyWithZone:(nullable NSZone *)zone;
@end

@protocol NSMutableCopying
- (id)mutableCopyWithZone:(nullable NSZone *)zone;
@end

NS_SWIFT_NAME(NSObjectProtocol)
@protocol NSObject
- (BOOL)isEqual:(nullable id)object;
- (BOOL)isNotEqualTo:(nullable id)object;
- (NSUInteger)hash;
- (null_unspecified Class)class NS_SWIFT_UNAVAILABLE("use 'type(of:)' instead");
- (id)self;
- (BOOL)isKindOfClass:(Class)aClass;
- (BOOL)isMemberOfClass:(Class)aClass;
- (BOOL)conformsToProtocol:(Protocol *)aProtocol;
- (BOOL)respondsToSelector:(SEL _Null_unspecified)aSelector;
- (null_unspecified id)performSelector:(SEL _Null_unspecified)aSelector withObject:(null_unspecified id)object;
- (void)performSelectorOnMainThread:(SEL)aSelector withObject:(nullable id)arg waitUntilDone:(BOOL)wait;
- (null_unspecified NSString *)description;
@end

NS_ROOT_CLASS
@interface NSObject <NSObject> {
    Class isa;
}

+ (void)load;
+ (void)initialize;
+ (instancetype)alloc NS_SWIFT_UNAVAILABLE("use object initializers instead");
+ (instancetype)allocWithZone:(null_unspecified NSZone *)zone NS_SWIFT_UNAVAILABLE("use object initializers instead");
+ (instancetype)new NS_SWIFT_UNAVAILABLE("use object initializers instead");
+ (null_unspecified Class)class NS_SWIFT_UNAVAILABLE("use 'self' instead");
+ (BOOL)isSubclassOfClass:(Class)aClass;
+ (BOOL)conformsToProtocol:(Protocol *)aProtocol;
- (instancetype)init NS_DESIGNATED_INITIALIZER;
- (void)dealloc NS_SWIFT_UNAVAILABLE("use 'deinit' to define a de-initializer");
/* The object of copyWithZone: and mutableCopyWithZone:. An object which has none (a view, a layer, a plain NSObject)
   cannot be copied: Apple's raises NSInvalidArgumentException (an unrecognized selector), this library ends the program
   with an unrecognized selector message, the same as an exception nobody catches. */
- (id)copy;
- (id)mutableCopy;
/* A class is its own copy, so it can be the key of a dictionary */
+ (null_unspecified id)copyWithZone:(null_unspecified NSZone *)zone NS_SWIFT_UNAVAILABLE("");
+ (null_unspecified id)mutableCopyWithZone:(null_unspecified NSZone *)zone NS_SWIFT_UNAVAILABLE("");

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSOBJECT_H */
