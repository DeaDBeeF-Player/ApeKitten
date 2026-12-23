/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* _CRFileErrors.h: the errors of Foundation's file operations (NSData, NSString, NSFileManager), made as on macOS */

#ifndef APEKITTEN_FOUNDATION_CRFILEERRORS_H
#define APEKITTEN_FOUNDATION_CRFILEERRORS_H

#import <Foundation/NSError.h>

/* An NSCocoaErrorDomain error for the failure `error` (an errno value, 0 for none) of reading (`writing` NO) or
   writing a file (making, moving and removing count as writing): its code is the NSFileRead...Error or
   NSFileWrite...Error which macOS gives for that errno value, and its user info has `path` (NSFilePathErrorKey), its
   file URL (NSURLErrorKey) and the NSPOSIXErrorDomain error of `error` (NSUnderlyingErrorKey). */
extern NSError *_CRFileError(int error, BOOL writing, NSString *path);

#endif /* APEKITTEN_FOUNDATION_CRFILEERRORS_H */
