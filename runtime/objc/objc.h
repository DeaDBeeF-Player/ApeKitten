#ifndef APPKITLINUX_OBJC_OBJC_H
#define APPKITLINUX_OBJC_OBJC_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct objc_class *Class;
typedef struct objc_object *id;
typedef const struct objc_selector *SEL;
typedef id (*IMP)(id, SEL, ...);

#ifdef __OBJC__
@class Protocol;
#else
typedef struct objc_protocol Protocol;
#endif

typedef bool BOOL;

#ifndef YES
#define YES ((BOOL)1)
#endif

#ifndef NO
#define NO ((BOOL)0)
#endif

#ifndef Nil
#define Nil ((Class)0)
#endif

#ifndef nil
#define nil ((void *)0)
#endif

#endif /* APPKITLINUX_OBJC_OBJC_H */
