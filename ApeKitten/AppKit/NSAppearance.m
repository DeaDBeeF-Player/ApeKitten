/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/AppKit.h>
#import "backend/_crb_theme.h"
#import <pthread.h>

NSString *const NSAppearanceNameAqua = @"NSAppearanceNameAqua";
NSString *const NSAppearanceNameDarkAqua = @"NSAppearanceNameDarkAqua";
NSString *const NSAppearanceNameVibrantLight = @"NSAppearanceNameVibrantLight";
NSString *const NSAppearanceNameVibrantDark = @"NSAppearanceNameVibrantDark";

@implementation NSAppearance {
    NSString *_name;
}

+ (NSAppearance *)appearanceNamed:(NSString *)name {
    static NSMutableDictionary<NSString *, NSAppearance *> *cache = nil;
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER; /* (threads which draw ask for appearances too) */
    NSString *key = name ?: NSAppearanceNameAqua;
    pthread_mutex_lock(&lock);
    if (!cache) cache = [NSMutableDictionary dictionary];
    NSAppearance *a = cache[key];
    if (!a) {
        a = [[self alloc] init];
        a->_name = [key copy];
        cache[key] = a;
    }
    pthread_mutex_unlock(&lock);
    return a;
}

+ (NSAppearance *)currentAppearance {
    return [self appearanceNamed:_crb_theme()->dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
}

- (NSString *)name { return _name; }

static BOOL _cr_appearance_name_is_dark(NSString *name) {
    return [name isEqualToString:NSAppearanceNameDarkAqua] || [name isEqualToString:NSAppearanceNameVibrantDark];
}

static BOOL _cr_appearance_name_is_light(NSString *name) {
    return [name isEqualToString:NSAppearanceNameAqua] || [name isEqualToString:NSAppearanceNameVibrantLight];
}

- (NSString *)bestMatchFromAppearancesWithNames:(NSArray<NSString *> *)appearances {
    BOOL dark = _cr_appearance_name_is_dark(_name);
    for (NSString *candidate in appearances) {
        if ([candidate isEqualToString:_name]) return candidate;
    }
    for (NSString *candidate in appearances) {
        if (dark ? _cr_appearance_name_is_dark(candidate) : _cr_appearance_name_is_light(candidate)) return candidate;
    }
    return nil;
}

- (BOOL)isEqual:(id)object {
    if (object == self) return YES;
    if (![object isKindOfClass:[NSAppearance class]]) return NO;
    return [_name isEqualToString:((NSAppearance *)object)->_name];
}

- (NSUInteger)hash {
    return [_name hash];
}

@end
