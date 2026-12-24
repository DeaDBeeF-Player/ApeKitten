/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_APPLE_OBJC_RUNTIME_H
#define APEKITTEN_APPLE_OBJC_RUNTIME_H

#include <objc/objc.h>
#include <stddef.h>

#if defined(__OBJC__) && defined(__has_attribute) && __has_attribute(ns_returns_retained)
#define OBJC_RETURNS_RETAINED __attribute__((ns_returns_retained))
#else
#define OBJC_RETURNS_RETAINED
#endif

id class_createInstance(Class cls, size_t extraBytes) OBJC_RETURNS_RETAINED;
id object_dispose(id obj);
Class object_getClass(id obj);
Class objc_getClass(const char *name);
Class objc_lookUpClass(const char *name);
Class class_getSuperclass(Class cls);
Class object_setClass(id obj, Class cls);
Class objc_allocateClassPair(Class superclass, const char *name, size_t extraBytes);
void objc_registerClassPair(Class cls);
BOOL class_addMethod(Class cls, SEL name, IMP imp, const char *types);
const char *class_getMethodTypeEncoding(Class cls, SEL sel);
const char *sel_getName(SEL sel);
SEL sel_registerName(const char *name);
BOOL sel_isEqual(SEL lhs, SEL rhs);
const char *class_getName(Class cls);
BOOL class_respondsToSelector(Class cls, SEL sel);
IMP class_getMethodImplementation(Class cls, SEL sel);
/* The lists are allocated: free() them (NULL for an empty one) */
Class *objc_copyClassList(unsigned int *outCount);
size_t class_getInstanceSize(Class cls);
/* The instance variables which the class itself declares, without those of its superclasses */
typedef struct objc_ivar *Ivar;
Ivar *class_copyIvarList(Class cls, unsigned int *outCount);
const char *ivar_getName(Ivar ivar);
const char *ivar_getTypeEncoding(Ivar ivar);
ptrdiff_t ivar_getOffset(Ivar ivar);
BOOL class_conformsToProtocol(Class cls, Protocol *protocol);
const char *protocol_getName(Protocol *protocol);

/* The receiver and the class where the method lookup starts, for sending a message to super (objc_msgSendSuper). */
struct objc_super {
    id receiver;
    Class super_class;
};

/* What clang emits for [super ...] with the Apple runtime: the lookup starts at the superclass of current_class
 * (the class where the calling method is defined) */
struct objc_super2 {
    id receiver;
    Class current_class;
};

/* Not callable with this prototype: cast it to the function type of the method (like objc_msgSend; through (void *),
 * or clang warns with -Wcast-function-type-mismatch). A nil receiver (or a nil objc_super) returns zero. The _stret
 * entry points are for a struct returned in memory on x86_64, on aarch64 they are the same entry points. */
/* The first two have clang's own prototypes (it knows them as builtins; another one is a
 * -Wincompatible-library-redeclaration warning). */
id objc_msgSendSuper(struct objc_super *super, SEL op, ...);
void objc_msgSendSuper_stret(struct objc_super *super, SEL op, ...);
void objc_msgSendSuper2(void);
void objc_msgSendSuper2_stret(void);

int objc_sync_enter(id obj);
int objc_sync_exit(id obj);
void objc_enumerationMutation(id obj);

#endif /* APEKITTEN_APPLE_OBJC_RUNTIME_H */
