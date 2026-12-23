/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_FOUNDATION_NSURLSESSION_H
#define APEKITTEN_FOUNDATION_NSURLSESSION_H

#import <Foundation/NSObject.h>
#import <Foundation/NSData.h>
#import <Foundation/NSError.h>
#import <Foundation/NSURL.h>
#import <Foundation/NSURLRequest.h>

NS_ASSUME_NONNULL_BEGIN

/* The errors of a task, in NSURLErrorDomain (Apple: NSURLError.h) */
extern NSString *const NSURLErrorDomain;
enum {
    NSURLErrorUnknown = -1,
    NSURLErrorCancelled = -999,
    NSURLErrorBadURL = -1000,
    NSURLErrorTimedOut = -1001,
    NSURLErrorUnsupportedURL = -1002,
    NSURLErrorCannotFindHost = -1003,
    NSURLErrorCannotConnectToHost = -1004,
    NSURLErrorNetworkConnectionLost = -1005,
    NSURLErrorHTTPTooManyRedirects = -1007,
    NSURLErrorResourceUnavailable = -1008,
    NSURLErrorBadServerResponse = -1011,
    NSURLErrorFileDoesNotExist = -1100,
    NSURLErrorNoPermissionsToReadFile = -1102,
    NSURLErrorDataLengthExceedsMaximum = -1103,
    NSURLErrorSecureConnectionFailed = -1200,
    NSURLErrorServerCertificateUntrusted = -1202,
};

NS_SWIFT_NAME(URLResponse)
@interface NSURLResponse : NSObject <NSCopying>
@property (nullable, readonly, strong) NSURL *URL;
@property (nullable, readonly, copy) NSString *MIMEType;
@end

NS_SWIFT_NAME(URLSessionDataTask)
@interface NSURLSessionDataTask : NSObject <NSCopying>
- (void)resume;
- (void)cancel;
@end

NS_SWIFT_NAME(URLSession)
@interface NSURLSession : NSObject <NSCopying>

@property (class, readonly, strong) NSURLSession *sharedSession;

- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url
                        completionHandler:(void (^)(NSData *data, NSURLResponse *response, NSError *error))completionHandler;
/* The request is copied: what is changed in it afterwards has no effect on the task. Redirects are followed (20 at
   most) as on macOS: the method and the body stay, but 303, and 301 and 302 for a POST, make it a GET; the
   Authorization header is sent to the first address only. */
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request
                            completionHandler:(void (^)(NSData *data, NSURLResponse *response, NSError *error))completionHandler;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSURLSESSION_H */
