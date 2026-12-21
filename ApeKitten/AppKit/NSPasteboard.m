/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import <AppKit/AppKit.h>
#import "backend/_crb_pasteboard.h"
#import <stdlib.h>
#import <string.h>

/* The initializers here do not follow Apple's chain of designated initializers which the headers declare
   (NS_DESIGNATED_INITIALIZER as in Apple's headers); they behave as they always did. */
#pragma clang diagnostic ignored "-Wobjc-designated-initializers"

/* --- Pasteboards: a typed store in the process, and the text of the general one on the system's clipboard --- */

NSPasteboardType const NSPasteboardTypeString = @"public.utf8-plain-text";
NSPasteboardType const NSPasteboardTypeFileURL = @"public.file-url";
NSPasteboardName const NSPasteboardNameGeneral = @"NSGeneralPboard";
NSPasteboardName const NSPasteboardNameDrag = @"NSDragPboard";
NSString *const NSFilenamesPboardType = @"NSFilenamesPboardType";
NSString *const NSStringPboardType = @"public.utf8-plain-text";

@implementation NSString (NSPasteboardSupport)

- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard {
    (void)pasteboard;
    return @[ NSPasteboardTypeString ];
}

- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    if ([type isEqualToString:NSPasteboardTypeString]) {
        return self;
    }
    return nil;
}

+ (NSArray<NSPasteboardType> *)readableTypesForPasteboard:(NSPasteboard *)pasteboard {
    (void)pasteboard;
    return @[ NSPasteboardTypeString ];
}

+ (NSPasteboardReadingOptions)readingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)pasteboard {
    (void)type; (void)pasteboard;
    return NSPasteboardReadingAsString;
}

- (instancetype)initWithPasteboardPropertyList:(id)propertyList ofType:(NSPasteboardType)type {
    (void)type;
    if ([propertyList isKindOfClass:[NSString class]]) {
        return [(NSString *)propertyList copy];
    }
    return nil;
}

@end

/* A URL is written to a pasteboard as a file URL (what the file drops of other programs carry) */
@implementation NSURL (NSPasteboardSupport)

- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard {
    (void)pasteboard;
    return @[ NSPasteboardTypeFileURL ];
}

- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    if ([type isEqualToString:NSPasteboardTypeFileURL]) {
        return [self absoluteString];
    }
    return nil;
}

+ (NSArray<NSPasteboardType> *)readableTypesForPasteboard:(NSPasteboard *)pasteboard {
    (void)pasteboard;
    return @[ NSPasteboardTypeFileURL ];
}

+ (NSPasteboardReadingOptions)readingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)pasteboard {
    (void)type; (void)pasteboard;
    return NSPasteboardReadingAsString;
}

- (instancetype)initWithPasteboardPropertyList:(id)propertyList ofType:(NSPasteboardType)type {
    (void)type;
    return [propertyList isKindOfClass:[NSString class]] ? [self initWithString:(NSString *)propertyList] : nil;
}

@end

@implementation NSPasteboardItem {
    NSMutableDictionary<NSPasteboardType, id> *_values;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _values = [NSMutableDictionary dictionary];
    }
    return self;
}

- (BOOL)setString:(NSString *)string forType:(NSPasteboardType)type {
    if (!string || !type) return NO;
    [_values setObject:[string copy] forKey:type];
    return YES;
}

- (NSString *)stringForType:(NSPasteboardType)type {
    id v = type ? [_values objectForKey:type] : nil;
    if ([v isKindOfClass:[NSData class]]) { /* what a pasteboard holds is bytes: a string is UTF-8 text */
        return [[NSString alloc] initWithData:v encoding:NSUTF8StringEncoding];
    }
    return [v isKindOfClass:[NSString class]] ? v : nil;
}

- (BOOL)setData:(NSData *)data forType:(NSPasteboardType)type {
    if (!data || !type) return NO;
    [_values setObject:data forKey:type];
    return YES;
}

- (NSData *)dataForType:(NSPasteboardType)type {
    id v = type ? [_values objectForKey:type] : nil;
    return [v isKindOfClass:[NSData class]] ? v : nil;
}

- (BOOL)setPropertyList:(id)propertyList forType:(NSPasteboardType)type {
    if (!propertyList || !type) return NO;
    [_values setObject:propertyList forKey:type];
    return YES;
}

- (NSArray<NSPasteboardType> *)writableTypesForPasteboard:(NSPasteboard *)pasteboard {
    (void)pasteboard;
    return [_values allKeys];
}

- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    return type ? [_values objectForKey:type] : nil;
}

@end

@implementation NSPasteboard {
    NSString *_name;
    NSMutableDictionary<NSString *, NSData *> *_dataByType;
    NSMutableArray<NSMutableDictionary<NSString *, NSData *> *> *_items;
    NSInteger _changeCount;
#ifdef _WIN32
    BOOL _synced;
    unsigned long _sequence; /* of the clipboard, when the content was last read or written */
#endif
}

/* The general pasteboard on Windows is the system's clipboard: read again when it has changed, and written out after
   every change */
- (void)_crSync {
#ifdef _WIN32
    if (![_name isEqualToString:NSPasteboardNameGeneral]) return;
    unsigned long sequence = _crb_pasteboard_sequence();
    if (_synced && sequence == _sequence) return;
    NSArray<_CRPasteboardItemData *> *items = _crb_pasteboard_read();
    if (!items) return;
    [self _crSetItems:items];
    if (_synced) _changeCount++;
    _synced = YES;
    _sequence = sequence;
#endif
}

- (void)_crPublish {
#ifdef _WIN32
    if (![_name isEqualToString:NSPasteboardNameGeneral]) return;
    _crb_pasteboard_write(_items);
    _synced = YES;
    _sequence = _crb_pasteboard_sequence();
#endif
}

- (NSArray<_CRPasteboardItemData *> *)_crItems {
    [self _crSync];
    return [_items copy];
}

- (void)_crSetItems:(NSArray<_CRPasteboardItemData *> *)items {
    [_items removeAllObjects];
    [_dataByType removeAllObjects];
    for (_CRPasteboardItemData *item in items) {
        NSMutableDictionary<NSString *, NSData *> *copy = [NSMutableDictionary dictionaryWithDictionary:item];
        [_items addObject:copy];
        [self _crMergeItem:copy];
    }
}

/* What the pasteboard answers for a type is what its first item with it has */
- (void)_crMergeItem:(NSDictionary<NSString *, NSData *> *)item {
    for (NSString *type in item) {
        if (![_dataByType objectForKey:type]) [_dataByType setObject:item[type] forKey:type];
    }
}

/* File URLs are also offered as the list of their paths */
- (NSData *)_crFilenames {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (NSDictionary<NSString *, NSData *> *item in _items) {
        NSData *data = item[NSPasteboardTypeFileURL];
        if (!data.length) continue;
        NSString *string = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        NSURL *url = string ? [NSURL URLWithString:string] : nil;
        if (url.isFileURL && url.path) [paths addObject:url.path];
    }
    return paths.count ? [NSKeyedArchiver archivedDataWithRootObject:paths] : nil;
}

- (NSInteger)changeCount {
    [self _crSync];
    return _changeCount;
}

static NSMutableDictionary<NSString *, NSPasteboard *> *g_pasteboards = nil;

+ (NSPasteboard *)generalPasteboard {
    return [self pasteboardWithName:NSPasteboardNameGeneral];
}

+ (NSPasteboard *)pasteboardWithName:(NSPasteboardName)name {
    if (!name) name = NSPasteboardNameGeneral;
    if (!g_pasteboards) {
        g_pasteboards = [NSMutableDictionary dictionary];
    }
    NSPasteboard *pb = g_pasteboards[name];
    if (!pb) {
        pb = [[NSPasteboard alloc] _initWithName:name];
        g_pasteboards[name] = pb;
    }
    return pb;
}

- (instancetype)_initWithName:(NSString *)name {
    self = [super init];
    if (self) {
        _name = [name copy];
        _dataByType = [NSMutableDictionary dictionary];
        _items = [NSMutableArray array];
    }
    return self;
}

- (NSPasteboardName)name { return _name; }
- (NSArray<NSPasteboardType> *)types {
    [self _crSync];
    NSArray<NSPasteboardType> *types = [_dataByType allKeys];
    if (![_dataByType objectForKey:NSFilenamesPboardType] && [self _crFilenames]) {
        types = [types arrayByAddingObject:NSFilenamesPboardType];
    }
    return types;
}
/* One item for each writer, as written (an item holds the data of its types) */
- (NSArray *)pasteboardItems {
    [self _crSync];
    NSMutableArray *result = [NSMutableArray array];
    for (NSDictionary<NSString *, NSData *> *itemDict in _items) {
        if (itemDict.count == 0) continue;
        NSPasteboardItem *item = [[NSPasteboardItem alloc] init];
        for (NSString *type in itemDict) [item setData:itemDict[type] forType:type];
        [result addObject:item];
    }
    return result;
}

- (NSInteger)clearContents {
    [self _crSync];
    [_dataByType removeAllObjects];
    [_items removeAllObjects];
    _changeCount++;
    [self _crPublish];
    return _changeCount;
}

- (NSInteger)declareTypes:(NSArray<NSPasteboardType> *)newTypes owner:(id)newOwner {
    (void)newTypes; (void)newOwner;
    return [self clearContents];
}

- (BOOL)setString:(NSString *)string forType:(NSPasteboardType)dataType {
    if (!string || !dataType) return NO;
    const char *s = [string UTF8String];
    NSData *d = [NSData dataWithBytes:s length:strlen(s)];
    BOOL ok = [self setData:d forType:dataType];
#ifndef _WIN32
    if (ok && [_name isEqualToString:NSPasteboardNameGeneral] && [dataType isEqualToString:NSPasteboardTypeString]) {
        _crb_pasteboard_set_text(s);
    }
#endif
    return ok;
}

- (NSString *)stringForType:(NSPasteboardType)dataType {
    NSData *d = [self dataForType:dataType];
    if (!d || !d.bytes) return nil;
    char *buf = (char *)malloc(d.length + 1);
    if (!buf) return nil;
    memcpy(buf, d.bytes, d.length);
    buf[d.length] = '\0';
    NSString *res = [NSString stringWithUTF8String:buf];
    free(buf);
    return res;
}

- (BOOL)setData:(NSData *)data forType:(NSPasteboardType)dataType {
    if (!data || !dataType) return NO;
    [self _crSync];
    [_dataByType setObject:data forKey:dataType];
    if (_items.count == 0) {
        [_items addObject:[NSMutableDictionary dictionary]];
    }
    [_items[0] setObject:data forKey:dataType];
    [self _crPublish];
    return YES;
}

- (NSData *)dataForType:(NSPasteboardType)dataType {
    if (!dataType) return nil;
    [self _crSync];
    NSData *data = [_dataByType objectForKey:dataType];
    if (!data && [dataType isEqualToString:NSFilenamesPboardType]) data = [self _crFilenames];
    return data;
}

- (id)propertyListForType:(NSPasteboardType)dataType {
    NSData *d = [self dataForType:dataType];
    if (!d) return nil;
    id unarchived = [NSKeyedUnarchiver unarchiveObjectWithData:d];
    if (unarchived) return unarchived;
    return [self stringForType:dataType];
}

- (BOOL)canReadItemWithDataConformingToTypes:(NSArray<NSString *> *)types {
    for (NSString *t in types) {
        if ([self dataForType:t] != nil) return YES;
    }
    return NO;
}

- (BOOL)writeObjects:(NSArray<id<NSPasteboardWriting>> *)objects {
    if (!objects) return NO;
    [self _crSync];
    for (id<NSPasteboardWriting> obj in objects) {
        NSMutableDictionary<NSString *, NSData *> *itemDict = [NSMutableDictionary dictionary];
        NSArray<NSPasteboardType> *types = [obj writableTypesForPasteboard:self];
        for (NSPasteboardType t in types) {
            id plist = [obj pasteboardPropertyListForType:t];
            NSData *data = nil;
            if ([plist isKindOfClass:[NSData class]]) {
                data = (NSData *)plist;
            } else if ([plist isKindOfClass:[NSString class]]) {
                const char *s = [(NSString *)plist UTF8String];
                data = [NSData dataWithBytes:s length:strlen(s)];
            } else if (plist) {
                data = [NSKeyedArchiver archivedDataWithRootObject:plist];
            }
            if (data) {
                [itemDict setObject:data forKey:t];
            }
        }
        [_items addObject:itemDict];
        [self _crMergeItem:itemDict];
    }
    [self _crPublish];
    return YES;
}

- (NSArray *)readObjectsForClasses:(NSArray<Class> *)classArray options:(NSDictionary *)options {
    (void)options;
    NSMutableArray *result = [NSMutableArray array];
    if (!classArray) return result;
    [self _crSync];

    for (NSDictionary<NSString *, NSData *> *itemDict in _items) {
        for (NSUInteger c = 0; c < classArray.count; c++) {
            Class cls = (Class)classArray[c];
            if ([cls respondsToSelector:@selector(readableTypesForPasteboard:)]) {
                NSArray<NSPasteboardType> *rtypes = [(id)cls readableTypesForPasteboard:self];
                BOOL matched = NO;
                for (NSPasteboardType t in rtypes) {
                    NSData *data = itemDict[t];
                    if (data) {
                        id obj = nil;
                        NSPasteboardReadingOptions ro = NSPasteboardReadingAsData;
                        if ([cls respondsToSelector:@selector(readingOptionsForType:pasteboard:)]) {
                            ro = [(id)cls readingOptionsForType:t pasteboard:self];
                        }
                        if (ro & NSPasteboardReadingAsKeyedArchive) {
                            /* the class is decoded from an archive (initWithCoder:) */
                            /* (AppKit does not insist on secure coding here: a program's class may decode its
                               members as it likes, the class of the result is checked) */
                            obj = [NSKeyedUnarchiver unarchiveObjectWithData:data];
                            if (obj && ![obj isKindOfClass:cls]) obj = nil;
                        } else {
                            id propertyList = data;
                            if (ro & NSPasteboardReadingAsString) {
                                propertyList = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                            }
                            if (propertyList) {
                                obj = [(id<NSPasteboardReading>)[cls alloc] initWithPasteboardPropertyList:propertyList
                                                                                                    ofType:t];
                            }
                        }
                        if (obj) {
                            [result addObject:obj];
                            matched = YES;
                            break;
                        }
                    }
                }
                if (matched) break;
            }
        }
    }
    return result;
}

@end
