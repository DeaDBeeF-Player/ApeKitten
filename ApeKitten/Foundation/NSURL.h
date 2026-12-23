/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSURL_H
#define APEKITTEN_FOUNDATION_NSURL_H

#import <Foundation/NSObject.h>
#import <Foundation/NSString.h>

NS_ASSUME_NONNULL_BEGIN

@class NSNumber;

/* The parts are those of Foundation on macOS: `path` is decoded (all escapes, "%2F" too, but in a file URL "%2F" and
   "%00" stay), without one trailing "/" ("http://h/a//" has "/a/"), empty for "http://h" and nil for a URL with no path
   of folders ("mailto:a@b") or one which is not UTF-8 when decoded; `host`, `user` and `password` are decoded, an IPv6
   host without its brackets, nil when empty; `port` is nil when the address has none (a port which is not digits makes
   URLWithString: nil); `query` and `fragment` are as written, not decoded. */
@interface NSURL : NSObject <NSCopying>

@property (nullable, readonly, copy) NSString *absoluteString;
@property (nullable, readonly, copy) NSString *scheme;
@property (nullable, readonly, copy) NSString *host;
@property (nullable, readonly, copy) NSNumber *port;
@property (nullable, readonly, copy) NSString *user;
@property (nullable, readonly, copy) NSString *password;
@property (nullable, readonly, copy) NSString *path;
@property (nullable, readonly, copy) NSString *query;
@property (nullable, readonly, copy) NSString *fragment;
@property (nullable, readonly, copy) NSString *lastPathComponent;
@property (nullable, readonly, copy) NSString *pathExtension;
@property (readonly, getter=isFileURL) BOOL fileURL;

+ (nullable instancetype)URLWithString:(NSString *)URLString;
+ (instancetype)fileURLWithPath:(NSString *)path;
+ (instancetype)fileURLWithPath:(NSString *)path isDirectory:(BOOL)isDir;
- (nullable instancetype)initWithString:(NSString *)URLString;
- (instancetype)initFileURLWithPath:(NSString *)path NS_DESIGNATED_INITIALIZER;
- (nullable NSURL *)URLByAppendingPathComponent:(NSString *)pathComponent;
- (nullable NSURL *)URLByAppendingPathComponent:(NSString *)pathComponent isDirectory:(BOOL)isDirectory;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSURL_H */
