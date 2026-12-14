#ifndef APPKITLINUX_OBJC_RUNTIME_H
#define APPKITLINUX_OBJC_RUNTIME_H

#include <objc/objc.h>
#include <stddef.h>

id class_createInstance(Class cls, size_t extraBytes);
id object_dispose(id obj);
Class object_getClass(id obj);
const char *sel_getName(SEL sel);
const char *class_getName(Class cls);
BOOL objc_registerSmallObjectClass_np(Class cls, uintptr_t mask);

#endif /* APPKITLINUX_OBJC_RUNTIME_H */
