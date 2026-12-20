/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/*
 * The items of a pasteboard as the formats of the clipboard and of a drag, and the general pasteboard on the system's
 * clipboard (backend/_crb_pasteboard.h).
 *
 * The private format holds everything, so nothing is lost between programs of this library: "CRPB", the number of
 * items, and for each item the number of its types and for each type the length and bytes of its name and of its data
 * (all numbers 32 bits). Other programs get CF_UNICODETEXT (the text of the items, a line each) and CF_HDROP (their
 * file URLs).
 */
#ifdef _WIN32

#import "_cr_win32_ui.h"
#import "_cr_win32_drag.h"
#include <stdlib.h>
#include <string.h>

#define CR_DROPFILES_SIZE 20 /* DROPFILES: offset of the names, a point, fNC, fWide */

uint32_t _cr_win32_private_format(void) {
    static UINT format;
    if (!format) format = RegisterClipboardFormatW(L"ApeKitten.Pasteboard");
    return format;
}

void _cr_win32_known_formats(uint32_t formats[3]) {
    formats[0] = _cr_win32_private_format();
    formats[1] = CF_HDROP;
    formats[2] = CF_UNICODETEXT;
}

void _cr_win32_collect_format(uint32_t format, const void *bytes, size_t length, void *context) {
    NSMutableDictionary *formats = (__bridge NSMutableDictionary *)context;
    formats[@(format)] = [NSData dataWithBytes:bytes length:length];
}

/* --- Encoding --- */

/* Bytes which grow; `failed` once memory has run out */
typedef struct {
    uint8_t *bytes;
    size_t length, capacity;
    BOOL failed;
} _CRBuffer;

static void _cr_put(_CRBuffer *out, const void *bytes, size_t length) {
    if (out->failed || !length) return;
    if (length > out->capacity - out->length) {
        size_t capacity = (out->length + length) * 2;
        uint8_t *grown = realloc(out->bytes, capacity);
        if (!grown) {
            out->failed = YES;
            return;
        }
        out->bytes = grown;
        out->capacity = capacity;
    }
    memcpy(out->bytes + out->length, bytes, length);
    out->length += length;
}

/* The buffer's bytes as data (nil after a failure); the buffer is gone */
static NSData *_cr_take(_CRBuffer *out) {
    NSData *data = out->failed ? nil : [NSData dataWithBytes:out->bytes length:out->length];
    free(out->bytes);
    return data;
}

static void _cr_put_number(_CRBuffer *out, NSUInteger number) {
    uint32_t n = (uint32_t)number;
    _cr_put(out, &n, sizeof(n));
}

static NSData *_cr_encode_private(NSArray<_CRPasteboardItemData *> *items) {
    _CRBuffer out = { 0 };
    _cr_put(&out, "CRPB", 4);
    _cr_put_number(&out, items.count);
    for (_CRPasteboardItemData *item in items) {
        _cr_put_number(&out, item.count);
        for (NSString *type in item) {
            const char *name = type.UTF8String;
            NSData *data = item[type];
            _cr_put_number(&out, strlen(name));
            _cr_put(&out, name, strlen(name));
            _cr_put_number(&out, data.length);
            _cr_put(&out, data.bytes, data.length);
        }
    }
    return _cr_take(&out);
}

static NSString *_cr_text_of(NSData *data) {
    if (!data.length) return nil;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

/* The path of a file URL as Windows writes it, nil for anything else */
static NSString *_cr_path_of_url(NSString *string) {
    NSURL *url = string.length ? [NSURL URLWithString:string] : nil;
    if (!url.isFileURL || !url.path.length) return nil;
    return [url.path stringByReplacingOccurrencesOfString:@"/" withString:@"\\"];
}

static void _cr_append_wide(_CRBuffer *out, NSString *string) {
    WCHAR *wide = _cr_win32_wstring(string);
    if (wide) _cr_put(out, wide, (wcslen(wide) + 1) * sizeof(WCHAR));
    free(wide);
}

static NSData *_cr_encode_files(NSArray<_CRPasteboardItemData *> *items) {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    for (_CRPasteboardItemData *item in items) {
        NSString *path = _cr_path_of_url(_cr_text_of(item[NSPasteboardTypeFileURL]));
        if (path) {
            [paths addObject:path];
            continue;
        }
        NSData *names = item[NSFilenamesPboardType];
        id list = names ? [NSKeyedUnarchiver unarchiveObjectWithData:names] : nil;
        for (id name in [list isKindOfClass:[NSArray class]] ? (NSArray *)list : @[]) {
            if ([name isKindOfClass:[NSString class]]) {
                [paths addObject:[(NSString *)name stringByReplacingOccurrencesOfString:@"/" withString:@"\\"]];
            }
        }
    }
    if (!paths.count) return nil;
    uint32_t header[5] = { CR_DROPFILES_SIZE, 0, 0, 0, 1 }; /* wide names */
    _CRBuffer out = { 0 };
    _cr_put(&out, header, sizeof(header));
    for (NSString *path in paths) _cr_append_wide(&out, path);
    WCHAR end = 0;
    _cr_put(&out, &end, sizeof(end));
    return _cr_take(&out);
}

static NSData *_cr_encode_text(NSArray<_CRPasteboardItemData *> *items) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    BOOL any = NO;
    for (_CRPasteboardItemData *item in items) {
        NSData *data = item[NSPasteboardTypeString];
        if (!data) continue;
        any = YES;
        [lines addObject:_cr_text_of(data) ?: @""];
    }
    if (!any) return nil;
    NSString *text = [lines componentsJoinedByString:@"\n"];
    /* lines end with CR LF here */
    text = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    text = [text stringByReplacingOccurrencesOfString:@"\n" withString:@"\r\n"];
    _CRBuffer out = { 0 };
    _cr_append_wide(&out, text);
    return _cr_take(&out);
}

NSDictionary<NSNumber *, NSData *> *_cr_win32_encode_items(NSArray<_CRPasteboardItemData *> *items, BOOL text,
                                                           BOOL files) {
    NSMutableDictionary<NSNumber *, NSData *> *formats = [NSMutableDictionary dictionary];
    if (!items.count) return formats;
    NSData *own = _cr_encode_private(items);
    if (own) formats[@(_cr_win32_private_format())] = own;
    NSData *data = files ? _cr_encode_files(items) : nil;
    if (data) formats[@(CF_HDROP)] = data;
    data = text ? _cr_encode_text(items) : nil;
    if (data) formats[@(CF_UNICODETEXT)] = data;
    return formats;
}

/* --- Decoding --- */

typedef struct {
    const uint8_t *bytes;
    size_t length, at;
} _CRReader;

static BOOL _cr_get_number(_CRReader *r, uint32_t *number) {
    if (r->length - r->at < sizeof(*number)) return NO;
    memcpy(number, r->bytes + r->at, sizeof(*number));
    r->at += sizeof(*number);
    return YES;
}

static NSData *_cr_get_data(_CRReader *r) {
    uint32_t length;
    if (!_cr_get_number(r, &length) || r->length - r->at < length) return nil;
    NSData *data = [NSData dataWithBytes:r->bytes + r->at length:length];
    r->at += length;
    return data;
}

/* What another process has written: nil unless it is whole */
static NSArray<_CRPasteboardItemData *> *_cr_decode_private(NSData *data) {
    _CRReader r = { data.bytes, data.length, 4 };
    uint32_t count, types;
    if (data.length < 8 || memcmp(data.bytes, "CRPB", 4) != 0 || !_cr_get_number(&r, &count)) return nil;
    NSMutableArray<_CRPasteboardItemData *> *items = [NSMutableArray array];
    for (uint32_t i = 0; i < count; i++) {
        if (!_cr_get_number(&r, &types)) return nil;
        NSMutableDictionary<NSString *, NSData *> *item = [NSMutableDictionary dictionary];
        for (uint32_t t = 0; t < types; t++) {
            NSData *name = _cr_get_data(&r);
            NSData *value = name ? _cr_get_data(&r) : nil;
            NSString *type = value ? [[NSString alloc] initWithData:name encoding:NSUTF8StringEncoding] : nil;
            if (!type) return nil;
            item[type] = value;
        }
        [items addObject:item];
    }
    return items;
}

static NSString *_cr_string_of_wide(const WCHAR *wide, int length) {
    int bytes = length ? WideCharToMultiByte(CP_UTF8, 0, wide, length, NULL, 0, NULL, NULL) : 0;
    char *utf8 = calloc((size_t)bytes + 1, 1);
    if (utf8 && bytes) WideCharToMultiByte(CP_UTF8, 0, wide, length, utf8, bytes, NULL, NULL);
    NSString *string = utf8 ? [NSString stringWithUTF8String:utf8] : nil;
    free(utf8);
    return string;
}

/* The names of a DROPFILES block */
static NSArray<NSString *> *_cr_decode_files(NSData *data) {
    NSMutableArray<NSString *> *paths = [NSMutableArray array];
    uint32_t header[5];
    if (data.length < sizeof(header)) return paths;
    memcpy(header, data.bytes, sizeof(header));
    if (header[0] < sizeof(header) || header[0] > data.length) return paths;
    BOOL wide = header[4] != 0;
    size_t unit = wide ? sizeof(WCHAR) : 1;
    size_t count = (data.length - header[0]) / unit;
    /* (a copy which ends in zeros, whatever the block holds) */
    void *names = calloc(count + 2, unit);
    if (!names) return paths;
    memcpy(names, (const uint8_t *)data.bytes + header[0], count * unit);
    for (size_t at = 0; at < count;) {
        NSString *path = nil;
        size_t length;
        if (wide) {
            const WCHAR *name = (const WCHAR *)names + at;
            length = wcslen(name);
            path = length ? _cr_string_of_wide(name, (int)length) : nil;
        } else {
            const char *name = (const char *)names + at;
            length = strlen(name);
            int n = length ? MultiByteToWideChar(CP_ACP, 0, name, (int)length, NULL, 0) : 0;
            WCHAR *converted = calloc((size_t)n + 1, sizeof(WCHAR));
            if (converted && n) MultiByteToWideChar(CP_ACP, 0, name, (int)length, converted, n);
            path = converted && n ? _cr_string_of_wide(converted, n) : nil;
            free(converted);
        }
        if (!length) break;
        /* Foundation takes paths apart at slashes, which Windows accepts too */
        if (path) [paths addObject:[path stringByReplacingOccurrencesOfString:@"\\" withString:@"/"]];
        at += length + 1;
    }
    free(names);
    return paths;
}

static NSData *_cr_utf8(NSString *string) {
    const char *s = string.UTF8String ?: "";
    return [NSData dataWithBytes:s length:strlen(s)];
}

NSArray<_CRPasteboardItemData *> *_cr_win32_decode_items(NSDictionary<NSNumber *, NSData *> *formats) {
    NSData *data = formats[@(_cr_win32_private_format())];
    NSArray<_CRPasteboardItemData *> *own = data ? _cr_decode_private(data) : nil;
    if (own) return own;

    NSMutableArray<NSMutableDictionary<NSString *, NSData *> *> *items = [NSMutableArray array];
    data = formats[@(CF_HDROP)];
    for (NSString *path in data ? _cr_decode_files(data) : @[]) {
        NSURL *url = [NSURL fileURLWithPath:path];
        if (!url) continue;
        NSMutableDictionary<NSString *, NSData *> *item = [NSMutableDictionary dictionary];
        item[NSPasteboardTypeFileURL] = _cr_utf8(url.absoluteString);
        [items addObject:item];
    }
    data = formats[@(CF_UNICODETEXT)];
    if (data) {
        const WCHAR *wide = data.bytes;
        size_t length = 0, limit = data.length / sizeof(WCHAR);
        while (length < limit && wide[length]) length++;
        NSString *text = _cr_string_of_wide(wide, (int)length);
        text = [text stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
        if (text) {
            if (!items.count) [items addObject:[NSMutableDictionary dictionary]];
            items[0][NSPasteboardTypeString] = _cr_utf8(text);
        }
    }
    return items;
}

/* --- The general pasteboard --- */

void _crb_pasteboard_write(NSArray<_CRPasteboardItemData *> *items) {
    NSDictionary<NSNumber *, NSData *> *formats = _cr_win32_encode_items(items, YES, YES);
    _CRClipData data[3];
    size_t count = 0;
    for (NSNumber *format in formats) {
        if (count == 3) break;
        data[count].format = format.unsignedIntValue;
        data[count].bytes = formats[format].bytes;
        data[count].length = formats[format].length;
        count++;
    }
    _cr_clipboard_write(data, count);
}

NSArray<_CRPasteboardItemData *> *_crb_pasteboard_read(void) {
    uint32_t wanted[3];
    _cr_win32_known_formats(wanted);
    NSMutableDictionary<NSNumber *, NSData *> *formats = [NSMutableDictionary dictionary];
    if (!_cr_clipboard_read(wanted, 3, _cr_win32_collect_format, (__bridge void *)formats)) return nil;
    return _cr_win32_decode_items(formats);
}

unsigned long _crb_pasteboard_sequence(void) {
    return _cr_clipboard_sequence();
}

#endif /* _WIN32 */
