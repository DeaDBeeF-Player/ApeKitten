#import <stddef.h>
#import <stdint.h>
#import <stdbool.h>
#import <objc/objc.h>

#ifndef NSInteger
typedef intptr_t NSInteger;
typedef uintptr_t NSUInteger;
#endif

#ifndef NS_ENUM
#define NS_ENUM(_type, _name) enum _name : _type _name; enum _name : _type
#endif

#ifndef NS_ROOT_CLASS
#if __has_attribute(objc_root_class)
#define NS_ROOT_CLASS __attribute__((objc_root_class))
#else
#define NS_ROOT_CLASS
#endif
#endif

@class NSString;

void NSLog(NSString *format, ...);
