/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSDATA_H
#define APEKITTEN_FOUNDATION_NSDATA_H

#import <Foundation/NSObject.h>

NS_ASSUME_NONNULL_BEGIN

@class NSString;
@class NSURL;
@class NSError;

typedef NS_OPTIONS(NSUInteger, NSDataSearchOptions) {
    NSDataSearchBackwards = 1UL << 0,
    NSDataSearchAnchored = 1UL << 1
} NS_SWIFT_NAME(NSData.SearchOptions);

/* Taken and ignored: a file is always read into memory */
typedef NS_OPTIONS(NSUInteger, NSDataReadingOptions) {
    NSDataReadingMappedIfSafe NS_SWIFT_NAME(mappedIfSafe) = 1UL << 0,
    NSDataReadingUncached NS_SWIFT_NAME(uncached) = 1UL << 1,
    NSDataReadingMappedAlways NS_SWIFT_NAME(alwaysMapped) = 1UL << 3,
} NS_SWIFT_NAME(NSData.ReadingOptions);

typedef NS_OPTIONS(NSUInteger, NSDataWritingOptions) {
    /* into a new file next to it, which then replaces the file (a failure leaves the old file as it was) */
    NSDataWritingAtomic NS_SWIFT_NAME(atomic) = 1UL << 0,
    /* fail (NSFileWriteFileExistsError) when there is a file already; not together with NSDataWritingAtomic */
    NSDataWritingWithoutOverwriting NS_SWIFT_NAME(withoutOverwriting) = 1UL << 1,
} NS_SWIFT_NAME(NSData.WritingOptions);

/*
 * Out of range (Apple raises NSRangeException): a range is clamped to the data; a range which starts behind the end
 * is empty (getBytes: copies nothing, subdataWithRange: returns empty data, and the edits of NSMutableData ignore it).
 *
 * copy gives an immutable copy of the same bytes (the object itself for an NSData which is not mutable), mutableCopy an
 * NSMutableData with a copy of the bytes.
 */
@interface NSData : NSObject <NSCopying, NSMutableCopying>

@property (readonly) const void *bytes NS_RETURNS_INNER_POINTER;
@property (readonly) NSUInteger length;

+ (instancetype)data;
+ (instancetype)dataWithBytes:(nullable const void *)bytes length:(NSUInteger)length;
/* The data takes the bytes (it frees them with free()) */
+ (instancetype)dataWithBytesNoCopy:(void *)bytes length:(NSUInteger)length;
+ (instancetype)dataWithBytesNoCopy:(void *)bytes length:(NSUInteger)length freeWhenDone:(BOOL)b;
+ (instancetype)dataWithData:(NSData *)data;
/* The errors of reading and writing files are those of macOS: an NSCocoaErrorDomain code (NSFileReadNoSuchFileError,
   NSFileNoSuchFileError, NSFileWriteNoPermissionError, NSFileWriteOutOfSpaceError...) with the path
   (NSFilePathErrorKey), its file URL (NSURLErrorKey) and the errno value of the system (an NSPOSIXErrorDomain error,
   NSUnderlyingErrorKey). Reading an empty path is NSFileReadInvalidFileNameError without any of them. A URL which is not
   a file URL is NSFileReadUnknownError (http addresses are not loaded) or NSFileWriteUnsupportedSchemeError, with the
   URL. */
+ (nullable instancetype)dataWithContentsOfFile:(NSString *)path;
+ (nullable instancetype)dataWithContentsOfFile:(NSString *)path options:(NSDataReadingOptions)readOptionsMask error:(NSError **)errorPtr;
+ (nullable instancetype)dataWithContentsOfURL:(NSURL *)url;
+ (nullable instancetype)dataWithContentsOfURL:(NSURL *)url options:(NSDataReadingOptions)readOptionsMask error:(NSError **)errorPtr;
- (instancetype)initWithBytes:(nullable const void *)bytes length:(NSUInteger)length;
- (instancetype)initWithBytesNoCopy:(void *)bytes length:(NSUInteger)length;
- (instancetype)initWithBytesNoCopy:(void *)bytes length:(NSUInteger)length freeWhenDone:(BOOL)b;
- (instancetype)initWithData:(NSData *)data;
- (BOOL)isEqualToData:(NSData *)other;
- (void)getBytes:(void *)buffer length:(NSUInteger)length;
- (void)getBytes:(void *)buffer range:(NSRange)range;
- (NSData *)subdataWithRange:(NSRange)range;
/* The range of the first (the last, with NSDataSearchBackwards) place in `searchRange` where the bytes of `dataToFind`
   are; with NSDataSearchAnchored only at the start (the end, backwards) of `searchRange`; {NSNotFound, 0} when not
   found, and for empty `dataToFind` */
- (NSRange)rangeOfData:(NSData *)dataToFind options:(NSDataSearchOptions)mask range:(NSRange)searchRange NS_SWIFT_NAME(range(of:options:in:));
/* NO also when closing the file fails (what was buffered could not be written) */
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)useAuxiliaryFile;
- (BOOL)writeToFile:(NSString *)path options:(NSDataWritingOptions)writeOptionsMask error:(NSError **)errorPtr;
- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)atomically;
- (BOOL)writeToURL:(NSURL *)url options:(NSDataWritingOptions)writeOptionsMask error:(NSError **)errorPtr;
/* "{length = 5, bytes = 0x0102030405}"; from 25 bytes on the first 16 and the last 8: "{length = 25, bytes = 0x01080f16
   1d242b32 3940474e 555c636a ... 787f868d 949ba2a9 }" */
- (NSString *)description;

@end

@interface NSMutableData : NSData

/* The bytes, to write to. Never NULL, also for empty data. May change when the data grows. */
@property (readonly) void *mutableBytes NS_RETURNS_INNER_POINTER;
/* Setting it: shorter, the data is cut; longer, the new bytes are zero */
@property (readwrite) NSUInteger length;

+ (nullable instancetype)dataWithCapacity:(NSUInteger)aNumItems;
/* Data of `length` bytes, all zero */
+ (nullable instancetype)dataWithLength:(NSUInteger)length;
- (nullable instancetype)initWithCapacity:(NSUInteger)capacity;
- (nullable instancetype)initWithLength:(NSUInteger)length;

- (void)increaseLengthBy:(NSUInteger)extraLength;
- (void)appendBytes:(const void *)bytes length:(NSUInteger)length NS_SWIFT_NAME(append(_:length:));
- (void)appendData:(NSData *)other;
/* The bytes of the range become `replacementLength` bytes from `replacementBytes` (the data grows or shrinks; NULL
   bytes with a length give zero bytes; length 0 deletes the range) */
- (void)replaceBytesInRange:(NSRange)range withBytes:(nullable const void *)replacementBytes length:(NSUInteger)replacementLength;
- (void)replaceBytesInRange:(NSRange)range withBytes:(const void *)bytes;
/* The bytes of the range become zero */
- (void)resetBytesInRange:(NSRange)range;
- (void)setData:(NSData *)data;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSDATA_H */
