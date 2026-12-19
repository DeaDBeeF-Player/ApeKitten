/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#import "_CRAppKitInternal.h"
#import <math.h>
#import <stdlib.h>

NSFontTextStyle const NSFontTextStyleTitle1 = @"NSFontTextStyleTitle1";
NSFontTextStyle const NSFontTextStyleTitle3 = @"NSFontTextStyleTitle3";
NSFontTextStyle const NSFontTextStyleBody = @"NSFontTextStyleBody";

NSString *const NSBaselineOffsetAttributeName = @"NSBaselineOffset";
NSString *const NSFilenamesPboardType = @"NSFilenamesPboardType";
NSString *const NSStringPboardType = @"public.utf8-plain-text";

/* --- TableRowView --- */

@implementation NSTableRowView
- (id)viewAtColumn:(NSInteger)column {
    return column == 0 ? self._firstCellView : nil;
}
@end

/* --- NSPasteboardItem --- */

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

NSString *NSFileTypeForHFSTypeCode(uint32_t hfsFileTypeCode) {
    (void)hfsFileTypeCode;
    return @"public.folder";
}
