/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSERROR_H
#define APEKITTEN_FOUNDATION_NSERROR_H

#import <Foundation/NSObject.h>
#import <Foundation/NSString.h>
#import <Foundation/NSDictionary.h>

NS_ASSUME_NONNULL_BEGIN

typedef NSString *NSErrorDomain;
typedef NSString *NSErrorUserInfoKey;

extern NSErrorDomain const NSCocoaErrorDomain;
extern NSErrorDomain const NSPOSIXErrorDomain;

extern NSErrorUserInfoKey const NSLocalizedDescriptionKey;
/* The error which caused this one: for a file error of NSCocoaErrorDomain, the NSPOSIXErrorDomain error of the system */
extern NSErrorUserInfoKey const NSUnderlyingErrorKey;
/* The path of the file which a file error is about */
extern NSErrorUserInfoKey const NSFilePathErrorKey;
/* Its URL (an NSURL) */
extern NSErrorUserInfoKey const NSURLErrorKey;
/* The encoding (an NSNumber) which a string could not be read or written in */
extern NSErrorUserInfoKey const NSStringEncodingErrorKey;

/* The codes of NSCocoaErrorDomain errors about files, as in Apple's FoundationErrors.h */
enum {
    NSFileNoSuchFileError = 4,
    NSFileReadUnknownError = 256,
    NSFileReadNoPermissionError = 257,
    NSFileReadInvalidFileNameError = 258,
    NSFileReadCorruptFileError = 259,
    NSFileReadNoSuchFileError = 260,
    NSFileReadInapplicableStringEncodingError = 261,
    NSFileReadUnsupportedSchemeError = 262,
    NSFileReadTooLargeError = 263,
    NSFileWriteUnknownError = 512,
    NSFileWriteNoPermissionError = 513,
    NSFileWriteInvalidFileNameError = 514,
    NSFileWriteFileExistsError = 516,
    NSFileWriteInapplicableStringEncodingError = 517,
    NSFileWriteUnsupportedSchemeError = 518,
    NSFileWriteOutOfSpaceError = 640,
    NSFileWriteVolumeReadOnlyError = 642,
};

@interface NSError : NSObject <NSCopying>

@property (readonly, copy) NSString *domain;
@property (readonly) NSInteger code;
/* Never nil (an empty dictionary when the error was made without one) */
@property (readonly, copy) NSDictionary<NSErrorUserInfoKey, id> *userInfo;
/* The NSLocalizedDescriptionKey of the user info; otherwise, as on macOS, "The operation couldn’t be completed. " and
   the text of the errno value for an NSPOSIXErrorDomain error (and for a Cocoa error with an underlying one), or
   "The operation couldn’t be completed. (<domain> error <code>.)". Apple's own sentences for the Cocoa file errors
   ("The file “x” couldn’t be opened because there is no such file.") are not made. */
@property (readonly, copy) NSString *localizedDescription;

+ (instancetype)errorWithDomain:(NSErrorDomain)domain code:(NSInteger)code userInfo:(nullable NSDictionary<NSErrorUserInfoKey, id> *)dict NS_SWIFT_UNAVAILABLE("");
- (instancetype)initWithDomain:(NSErrorDomain)domain code:(NSInteger)code userInfo:(nullable NSDictionary<NSErrorUserInfoKey, id> *)dict NS_DESIGNATED_INITIALIZER;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSERROR_H */
