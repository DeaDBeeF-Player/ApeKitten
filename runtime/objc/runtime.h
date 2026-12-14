#ifndef APPKITLINUX_OBJC_RUNTIME_H
#define APPKITLINUX_OBJC_RUNTIME_H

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
const char *sel_getName(SEL sel);
const char *class_getName(Class cls);
BOOL class_respondsToSelector(Class cls, SEL sel);
IMP class_getMethodImplementation(Class cls, SEL sel);
BOOL objc_registerSmallObjectClass_np(Class cls, uintptr_t mask);

#endif /* APPKITLINUX_OBJC_RUNTIME_H */
