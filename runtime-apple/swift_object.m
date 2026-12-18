/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The root class of the Swift classes which have no Objective-C ancestor. On Apple's platforms it is part of the Swift
 * runtime; the compiler, with Objective-C interop on, emits every such class with this class as its superclass
 * (OBJC_CLASS_$__TtCs12_SwiftObject) and its metaclass as the superclass of the metaclass. The Swift runtime of the
 * Linux toolchain does not have it. objc_arc.c finds these objects by walking up to this class and counts them with
 * swift_retain and swift_release (the object has the Swift header, the Swift allocator made it). See swift/README.md.
 *
 * Only what the compiled Swift code sends: the type metadata accessor of such a class sends +self (objc_opt_self).
 */
#import <objc/runtime.h>

__attribute__((objc_root_class)) @interface _TtCs12_SwiftObject {
    Class isa;
}
+ (id)self;
+ (Class)class;
- (id)self;
- (Class)class;
- (BOOL)isEqual:(id)object;
- (unsigned long)hash;
@end

@implementation _TtCs12_SwiftObject

+ (id)self {
    return self;
}

+ (Class)class {
    return self;
}

- (id)self {
    return self;
}

- (Class)class {
    return object_getClass(self);
}

- (BOOL)isEqual:(id)object {
    return self == object;
}

- (unsigned long)hash {
    return (unsigned long)(__bridge void *)self;
}

@end
