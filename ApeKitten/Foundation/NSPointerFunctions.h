/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSPOINTERFUNCTIONS_H
#define APEKITTEN_FOUNDATION_NSPOINTERFUNCTIONS_H

#import <Foundation/NSObject.h>

NS_ASSUME_NONNULL_BEGIN

/*
 * How NSMapTable, NSHashTable and NSPointerArray hold their pointers: one memory option and one personality option,
 * with the values of Apple's header. The class NSPointerFunctions itself, the "WithPointerFunctions" initializers and
 * the C function API (NSCreateMapTable and the like) do not exist.
 *
 * Supported memory options: StrongMemory (retains an object), WeakMemory (an object which goes away leaves the
 * collection; the pointer reads as nil/NULL), OpaqueMemory (the pointer as it is, no retain). The others
 * (MallocMemory, MachVirtualMemory, the deprecated ZeroingWeakMemory) are taken as StrongMemory, WeakMemory.
 * Supported personalities: ObjectPersonality (isEqual: and hash), ObjectPointerPersonality and OpaquePersonality (the
 * pointer is the identity); the others are taken as OpaquePersonality. CopyIn copies the objects which are put in.
 */
typedef NS_OPTIONS(NSUInteger, NSPointerFunctionsOptions) {
    NSPointerFunctionsStrongMemory NS_SWIFT_NAME(strongMemory) = (0UL << 0),
    NSPointerFunctionsZeroingWeakMemory = (1UL << 0),
    NSPointerFunctionsOpaqueMemory = (2UL << 0),
    NSPointerFunctionsMallocMemory = (3UL << 0),
    NSPointerFunctionsMachVirtualMemory = (4UL << 0),
    NSPointerFunctionsWeakMemory = (5UL << 0),

    NSPointerFunctionsObjectPersonality NS_SWIFT_NAME(objectPersonality) = (0UL << 8),
    NSPointerFunctionsOpaquePersonality = (1UL << 8),
    NSPointerFunctionsObjectPointerPersonality = (2UL << 8),
    NSPointerFunctionsCStringPersonality = (3UL << 8),
    NSPointerFunctionsStructPersonality = (4UL << 8),
    NSPointerFunctionsIntegerPersonality = (5UL << 8),

    NSPointerFunctionsCopyIn = (1UL << 16),
};

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSPOINTERFUNCTIONS_H */
