/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <Foundation/Foundation.h>
#import <stdlib.h>
#import <string.h>

/*
 * Real keyed archiver/unarchiver backed by a typed JSON envelope + base64 binary data.
 * Supports NSString, NSNumber, NSData, NSArray, NSDictionary, NSURL, and any custom
 * NSCoding / NSSecureCoding class via NSClassFromString + initWithCoder: / encodeWithCoder:.
 */

@interface _CRKeyedCoder : NSCoder {
@public
    NSMutableDictionary *_dict;
    NSMutableArray *_decodedBuffers;
}
- (instancetype)initWithDictionary:(NSMutableDictionary *)dict;
@end

static id _cr_archive_value(id obj);
static id _cr_unarchive_value(id val);

/* whether the archiving or unarchiving which runs requires secure coding (unarchivedObjectOfClass:fromData:error: does,
   unarchiveObjectWithData: does not) */
static __thread BOOL g_requiresSecureCoding;
/* an object of the archiving which runs said that it cannot be encoded */
static __thread BOOL g_cannotEncode;
/* the unarchiving which runs met an object of another class than it was asked for: nothing more is decoded */
static __thread BOOL g_cannotDecode;

static const char g_base64[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

static NSString *_cr_base64_encode(NSData *data) {
    const unsigned char *in = data.bytes;
    size_t length = data.length;
    char *out = malloc((length + 2) / 3 * 4 + 1);
    if (!out) return @"";
    size_t o = 0;
    for (size_t i = 0; i < length; i += 3) {
        unsigned int v = (unsigned int)in[i] << 16;
        if (i + 1 < length) v |= (unsigned int)in[i + 1] << 8;
        if (i + 2 < length) v |= in[i + 2];
        out[o++] = g_base64[v >> 18 & 63];
        out[o++] = g_base64[v >> 12 & 63];
        out[o++] = i + 1 < length ? g_base64[v >> 6 & 63] : '=';
        out[o++] = i + 2 < length ? g_base64[v & 63] : '=';
    }
    out[o] = '\0';
    NSString *s = [NSString stringWithUTF8String:out];
    free(out);
    return s;
}

/* Characters outside the alphabet (line breaks) are skipped, '=' ends the data */
static NSData *_cr_base64_decode(NSString *string) {
    const char *in = [string UTF8String];
    unsigned char *out = malloc(strlen(in) / 4 * 3 + 3);
    if (!out) return nil;
    size_t o = 0;
    unsigned int v = 0;
    int bits = 0;
    for (; *in && *in != '='; in++) {
        const char *p = strchr(g_base64, *in);
        if (!p) continue;
        v = (v << 6) | (unsigned int)(p - g_base64);
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            out[o++] = (unsigned char)(v >> bits);
        }
    }
    NSData *data = [NSData dataWithBytes:out length:(NSUInteger)o];
    free(out);
    return data;
}

static id _cr_archive_value(id obj) {
    if (!obj) {
        return nil;
    }
    /* (a mutable string or data is marked, and comes back as one: it is not let through as another class) */
    if ([obj isKindOfClass:[NSMutableString class]]) {
        return @{ @"$t": @"str", @"v": (NSString *)obj, @"m": @YES };
    }
    if ([obj isKindOfClass:[NSString class]]) {
        return @{ @"$t": @"str", @"v": (NSString *)obj };
    }
    if ([obj isKindOfClass:[NSNumber class]]) {
        return @{ @"$t": @"num", @"v": (NSNumber *)obj };
    }
    if ([obj isKindOfClass:[NSData class]]) {
        NSData *d = (NSData *)obj;
        if ([obj isKindOfClass:[NSMutableData class]]) return @{ @"$t": @"data", @"v": _cr_base64_encode(d), @"m": @YES };
        return @{ @"$t": @"data", @"v": _cr_base64_encode(d) };
    }
    if ([obj isKindOfClass:[NSURL class]]) {
        NSURL *u = (NSURL *)obj;
        return @{ @"$t": @"url", @"v": u.absoluteString ? u.absoluteString : @"" };
    }
    if ([obj isKindOfClass:[NSArray class]]) {
        NSArray *arr = (NSArray *)obj;
        NSMutableArray *items = [NSMutableArray arrayWithCapacity:arr.count];
        for (NSUInteger i = 0; i < arr.count; i++) {
            id enc = _cr_archive_value(arr[i]);
            if (enc) [items addObject:enc];
        }
        return @{ @"$t": @"arr", @"v": items };
    }
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)obj;
        NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:dict.count];
        for (id k in dict) {
            id enc = _cr_archive_value([dict objectForKey:k]);
            if (enc) [out setObject:enc forKey:[k description]];
        }
        return @{ @"$t": @"dict", @"v": out };
    }
    if ([obj respondsToSelector:@selector(encodeWithCoder:)]) {
        NSMutableDictionary *fields = [NSMutableDictionary dictionary];
        _CRKeyedCoder *coder = [[_CRKeyedCoder alloc] initWithDictionary:fields];
        [(id<NSCoding>)obj encodeWithCoder:coder];
        NSString *clsName = NSStringFromClass([obj class]);
        return @{ @"$t": @"obj", @"c": clsName ? clsName : @"NSObject", @"v": fields };
    }
    return nil;
}

static id _cr_unarchive_value(id val) {
    if (!val || ![val isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSDictionary *env = (NSDictionary *)val;
    NSString *t = [env objectForKey:@"$t"];
    id v = [env objectForKey:@"v"];
    if (!t) return nil;
    BOOL mutable = [env objectForKey:@"m"] != nil;

    if ([t isEqualToString:@"str"]) {
        if (![v isKindOfClass:[NSString class]]) return nil;
        return mutable ? [v mutableCopy] : v;
    }
    if ([t isEqualToString:@"num"]) {
        return [v isKindOfClass:[NSNumber class]] ? v : nil;
    }
    if ([t isEqualToString:@"data"]) {
        if (![v isKindOfClass:[NSString class]]) return nil;
        NSData *data = _cr_base64_decode((NSString *)v);
        return mutable ? [data mutableCopy] : data;
    }
    if ([t isEqualToString:@"url"]) {
        return [v isKindOfClass:[NSString class]] ? [NSURL URLWithString:(NSString *)v] : nil;
    }
    if ([t isEqualToString:@"arr"]) {
        if (![v isKindOfClass:[NSArray class]]) return nil;
        NSArray *items = (NSArray *)v;
        NSMutableArray *res = [NSMutableArray arrayWithCapacity:items.count];
        for (NSUInteger i = 0; i < items.count; i++) {
            id dec = _cr_unarchive_value(items[i]);
            if (dec) [res addObject:dec];
        }
        return res;
    }
    if ([t isEqualToString:@"dict"]) {
        if (![v isKindOfClass:[NSDictionary class]]) return nil;
        NSDictionary *raw = (NSDictionary *)v;
        NSMutableDictionary *res = [NSMutableDictionary dictionaryWithCapacity:raw.count];
        for (NSString *k in raw) {
            id dec = _cr_unarchive_value([raw objectForKey:k]);
            if (dec) [res setObject:dec forKey:k];
        }
        return res;
    }
    if ([t isEqualToString:@"obj"]) {
        NSString *clsName = [env objectForKey:@"c"];
        Class cls = NSClassFromString(clsName);
        if (!cls || ![v isKindOfClass:[NSDictionary class]]) return nil;
        _CRKeyedCoder *coder = [[_CRKeyedCoder alloc] initWithDictionary:[(NSDictionary *)v mutableCopy]];
        id inst = [(id<NSCoding>)[cls alloc] initWithCoder:coder];
        return inst;
    }
    return nil;
}

/* Whether secure coding gives out `obj` when an object of the class was asked for. Apple's lets strings, numbers and data
   through whatever the class is (they are the archive's own values and no objects of a class it names; a blob of data
   decoded as an array), but not mutable strings and data. */
static BOOL _cr_class_is_allowed(id obj, Class cls) {
    if (!obj || !cls || [obj isKindOfClass:cls]) return YES;
    if ([obj isKindOfClass:[NSString class]]) return ![obj isKindOfClass:[NSMutableString class]];
    if ([obj isKindOfClass:[NSData class]]) return ![obj isKindOfClass:[NSMutableData class]];
    return [obj isKindOfClass:[NSNumber class]];
}

@implementation NSCoder

- (BOOL)allowsKeyedCoding { return YES; }
- (BOOL)requiresSecureCoding { return NO; }

/* Called in encodeWithCoder: by an object which has no archived form: the whole archive fails */
- (void)_cr_cannotEncode { g_cannotEncode = YES; }

- (void)encodeObject:(id)object forKey:(NSString *)key { (void)object; (void)key; }
- (void)encodeBool:(BOOL)value forKey:(NSString *)key { (void)value; (void)key; }
- (void)encodeInt:(int)value forKey:(NSString *)key { (void)value; (void)key; }
- (void)encodeInteger:(NSInteger)value forKey:(NSString *)key { (void)value; (void)key; }
- (void)encodeInt64:(int64_t)value forKey:(NSString *)key { (void)value; (void)key; }
- (void)encodeFloat:(float)value forKey:(NSString *)key { (void)value; (void)key; }
- (void)encodeDouble:(double)value forKey:(NSString *)key { (void)value; (void)key; }
- (void)encodeBytes:(const uint8_t *)bytes length:(NSUInteger)length forKey:(NSString *)key { (void)bytes; (void)length; (void)key; }

- (BOOL)containsValueForKey:(NSString *)key { (void)key; return NO; }
- (id)decodeObjectForKey:(NSString *)key { (void)key; return nil; }
- (id)decodeObjectOfClass:(Class)aClass forKey:(NSString *)key { (void)aClass; (void)key; return nil; }
- (BOOL)decodeBoolForKey:(NSString *)key { (void)key; return NO; }
- (int)decodeIntForKey:(NSString *)key { (void)key; return 0; }
- (NSInteger)decodeIntegerForKey:(NSString *)key { (void)key; return 0; }
- (int64_t)decodeInt64ForKey:(NSString *)key { (void)key; return 0; }
- (float)decodeFloatForKey:(NSString *)key { (void)key; return 0.0f; }
- (double)decodeDoubleForKey:(NSString *)key { (void)key; return 0.0; }
- (const uint8_t *)decodeBytesForKey:(NSString *)key returnedLength:(NSUInteger *)lengthp {
    (void)key;
    if (lengthp) *lengthp = 0;
    return NULL;
}

@end

@implementation _CRKeyedCoder

- (instancetype)initWithDictionary:(NSMutableDictionary *)dict {
    self = [super init];
    if (self) {
        _dict = dict ? dict : [NSMutableDictionary dictionary];
        _decodedBuffers = [NSMutableArray array];
    }
    return self;
}

- (BOOL)requiresSecureCoding { return g_requiresSecureCoding; }

- (void)encodeObject:(id)object forKey:(NSString *)key {
    if (!key || !object) return;
    id enc = _cr_archive_value(object);
    if (enc) [_dict setObject:enc forKey:key];
}

- (void)encodeBool:(BOOL)value forKey:(NSString *)key {
    if (key) [_dict setObject:@{ @"$t": @"num", @"v": @(value) } forKey:key];
}

- (void)encodeInt:(int)value forKey:(NSString *)key {
    if (key) [_dict setObject:@{ @"$t": @"num", @"v": @(value) } forKey:key];
}

- (void)encodeInteger:(NSInteger)value forKey:(NSString *)key {
    if (key) [_dict setObject:@{ @"$t": @"num", @"v": @(value) } forKey:key];
}

- (void)encodeInt64:(int64_t)value forKey:(NSString *)key {
    if (key) [_dict setObject:@{ @"$t": @"num", @"v": [NSNumber numberWithLongLong:value] } forKey:key];
}

- (void)encodeFloat:(float)value forKey:(NSString *)key {
    if (key) [_dict setObject:@{ @"$t": @"num", @"v": [NSNumber numberWithDouble:(double)value] } forKey:key];
}

- (void)encodeDouble:(double)value forKey:(NSString *)key {
    if (key) [_dict setObject:@{ @"$t": @"num", @"v": [NSNumber numberWithDouble:value] } forKey:key];
}

- (void)encodeBytes:(const uint8_t *)bytes length:(NSUInteger)length forKey:(NSString *)key {
    if (!key) return;
    NSData *d = [NSData dataWithBytes:bytes length:length];
    [self encodeObject:d forKey:key];
}

- (BOOL)containsValueForKey:(NSString *)key {
    return key && [_dict objectForKey:key] != nil;
}

- (id)decodeObjectForKey:(NSString *)key {
    if (!key || g_cannotDecode) return nil;
    return _cr_unarchive_value([_dict objectForKey:key]);
}

- (id)decodeObjectOfClass:(Class)aClass forKey:(NSString *)key {
    id obj = [self decodeObjectForKey:key];
    /* only an unarchiver which requires secure coding checks the class (as Apple's): a program's class which names
       another class than the one it archived decodes in the others. An object of another class fails the whole archive. */
    if (g_requiresSecureCoding && !_cr_class_is_allowed(obj, aClass)) {
        g_cannotDecode = YES;
        return nil;
    }
    return obj;
}

- (BOOL)decodeBoolForKey:(NSString *)key {
    id v = [self decodeObjectForKey:key];
    return [v isKindOfClass:[NSNumber class]] ? [(NSNumber *)v boolValue] : NO;
}

- (int)decodeIntForKey:(NSString *)key {
    id v = [self decodeObjectForKey:key];
    return [v isKindOfClass:[NSNumber class]] ? [(NSNumber *)v intValue] : 0;
}

- (NSInteger)decodeIntegerForKey:(NSString *)key {
    id v = [self decodeObjectForKey:key];
    return [v isKindOfClass:[NSNumber class]] ? [(NSNumber *)v integerValue] : 0;
}

- (int64_t)decodeInt64ForKey:(NSString *)key {
    id v = [self decodeObjectForKey:key];
    return [v isKindOfClass:[NSNumber class]] ? (int64_t)[(NSNumber *)v longLongValue] : 0;
}

- (float)decodeFloatForKey:(NSString *)key {
    id v = [self decodeObjectForKey:key];
    return [v isKindOfClass:[NSNumber class]] ? [(NSNumber *)v floatValue] : 0.0f;
}

- (double)decodeDoubleForKey:(NSString *)key {
    id v = [self decodeObjectForKey:key];
    return [v isKindOfClass:[NSNumber class]] ? [(NSNumber *)v doubleValue] : 0.0;
}

- (const uint8_t *)decodeBytesForKey:(NSString *)key returnedLength:(NSUInteger *)lengthp {
    id v = [self decodeObjectForKey:key];
    if (![v isKindOfClass:[NSData class]]) {
        if (lengthp) *lengthp = 0;
        return NULL;
    }
    NSData *d = (NSData *)v;
    [_decodedBuffers addObject:d];
    if (lengthp) *lengthp = d.length;
    return (const uint8_t *)d.bytes;
}

@end

@implementation NSKeyedArchiver

+ (NSData *)archivedDataWithRootObject:(id)rootObject {
    return [self archivedDataWithRootObject:rootObject requiringSecureCoding:NO error:nil];
}

+ (NSData *)archivedDataWithRootObject:(id)rootObject
                 requiringSecureCoding:(BOOL)requiresSecureCoding
                                 error:(NSError **)error {
    BOOL wasSecure = g_requiresSecureCoding, couldNot = g_cannotEncode;
    g_requiresSecureCoding = requiresSecureCoding;
    g_cannotEncode = NO;
    id encoded = _cr_archive_value(rootObject);
    if (g_cannotEncode) encoded = nil;
    g_requiresSecureCoding = wasSecure;
    g_cannotEncode = couldNot;
    if (!encoded) {
        if (error) *error = [NSError errorWithDomain:@"NSCocoaErrorDomain" code:4866 userInfo:nil];
        return nil;
    }
    return [NSJSONSerialization dataWithJSONObject:encoded options:0 error:error];
}

@end

@implementation NSKeyedUnarchiver

+ (id)unarchiveObjectWithData:(NSData *)data {
    return [self _unarchivedObjectOfClass:Nil fromData:data secure:NO error:nil];
}

+ (id)unarchivedObjectOfClass:(Class)cls fromData:(NSData *)data error:(NSError **)error {
    return [self _unarchivedObjectOfClass:cls fromData:data secure:YES error:error];
}

+ (id)_unarchivedObjectOfClass:(Class)cls fromData:(NSData *)data secure:(BOOL)secure error:(NSError **)error {
    id raw = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (!raw) return nil;
    BOOL was = g_requiresSecureCoding, couldNot = g_cannotDecode;
    g_requiresSecureCoding = secure;
    g_cannotDecode = NO;
    id obj = _cr_unarchive_value(raw);
    BOOL failed = g_cannotDecode;
    g_requiresSecureCoding = was;
    g_cannotDecode = couldNot;
    if (failed || !_cr_class_is_allowed(obj, cls)) {
        if (error) *error = [NSError errorWithDomain:@"NSCocoaErrorDomain" code:4864 userInfo:nil];
        return nil;
    }
    return obj;
}

@end
