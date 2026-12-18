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

NS_ASSUME_NONNULL_BEGIN

@class NSURLRequest;

NS_SWIFT_NAME(URLResponse)
@interface NSURLResponse : NSObject
@property (nullable, readonly, strong) NSURL *URL;
@property (nullable, readonly, copy) NSString *MIMEType;
@end

NS_SWIFT_NAME(URLSessionDataTask)
@interface NSURLSessionDataTask : NSObject
- (void)resume;
- (void)cancel;
@end

NS_SWIFT_NAME(URLSession)
@interface NSURLSession : NSObject

+ (NSURLSession *)sharedSession;

- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url
                        completionHandler:(void (^)(NSData *data, NSURLResponse *response, NSError *error))completionHandler;
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request
                            completionHandler:(void (^)(NSData *data, NSURLResponse *response, NSError *error))completionHandler;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSURLSESSION_H */
