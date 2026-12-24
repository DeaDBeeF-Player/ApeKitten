/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

/* What works, what is only stored and what is missing: docs/STUBS.md */

#ifndef APEKITTEN_FOUNDATION_NSURLREQUEST_H
#define APEKITTEN_FOUNDATION_NSURLREQUEST_H

#import <Foundation/NSObject.h>
#import <Foundation/NSData.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSString.h>
#import <Foundation/NSURL.h>

NS_ASSUME_NONNULL_BEGIN

/* There is no cache of answers: every request goes to the server */
typedef NS_ENUM(NSUInteger, NSURLRequestCachePolicy) {
    NSURLRequestUseProtocolCachePolicy = 0,
    NSURLRequestReloadIgnoringLocalCacheData = 1,
    NSURLRequestReloadIgnoringLocalAndRemoteCacheData = 4, /* sends "Cache-Control: no-cache" */
    NSURLRequestReloadIgnoringCacheData = NSURLRequestReloadIgnoringLocalCacheData,
    NSURLRequestReturnCacheDataElseLoad = 2,
    NSURLRequestReturnCacheDataDontLoad = 3, /* fails with NSURLErrorResourceUnavailable */
    NSURLRequestReloadRevalidatingCacheData = 5,
} NS_SWIFT_NAME(NSURLRequest.CachePolicy);

typedef NS_ENUM(NSUInteger, NSURLRequestNetworkServiceType) {
    NSURLNetworkServiceTypeDefault NS_SWIFT_NAME(default) = 0,
    NSURLNetworkServiceTypeVoIP NS_SWIFT_NAME(voip) = 1,
    NSURLNetworkServiceTypeVideo NS_SWIFT_NAME(video) = 2,
    NSURLNetworkServiceTypeBackground NS_SWIFT_NAME(background) = 3,
    NSURLNetworkServiceTypeVoice NS_SWIFT_NAME(voice) = 4,
    NSURLNetworkServiceTypeResponsiveData NS_SWIFT_NAME(responsiveData) = 6,
    NSURLNetworkServiceTypeAVStreaming NS_SWIFT_NAME(avStreaming) = 8,
    NSURLNetworkServiceTypeResponsiveAV NS_SWIFT_NAME(responsiveAV) = 9,
    NSURLNetworkServiceTypeCallSignaling NS_SWIFT_NAME(callSignaling) = 11,
} NS_SWIFT_NAME(NSURLRequest.NetworkServiceType);

typedef NS_ENUM(NSUInteger, NSURLRequestAttribution) {
    NSURLRequestAttributionDeveloper = 0,
    NSURLRequestAttributionUser = 1,
} NS_SWIFT_NAME(NSURLRequest.Attribution);

/* A copy of a request is immutable, a mutableCopy is an NSMutableURLRequest. As on macOS, -isEqual: does not look at the
   body and the timeout. */
@interface NSURLRequest : NSObject <NSCopying, NSMutableCopying>

+ (instancetype)requestWithURL:(NSURL *)URL;
+ (instancetype)requestWithURL:(NSURL *)URL
                   cachePolicy:(NSURLRequestCachePolicy)cachePolicy
               timeoutInterval:(NSTimeInterval)timeoutInterval;
- (instancetype)initWithURL:(NSURL *)URL;
- (instancetype)initWithURL:(NSURL *)URL
                cachePolicy:(NSURLRequestCachePolicy)cachePolicy
            timeoutInterval:(NSTimeInterval)timeoutInterval NS_DESIGNATED_INITIALIZER;

@property (nullable, readonly, copy) NSURL *URL;
@property (readonly) NSURLRequestCachePolicy cachePolicy;
/* The seconds without data after which it fails with NSURLErrorTimedOut: 60 by default, no limit for 0 */
@property (readonly) NSTimeInterval timeoutInterval;
@property (nullable, readonly, copy) NSString *HTTPMethod;
/* nil without any; looking up a field ignores the case of its name */
@property (nullable, readonly, copy) NSDictionary<NSString *, NSString *> *allHTTPHeaderFields;
- (nullable NSString *)valueForHTTPHeaderField:(NSString *)field;
@property (nullable, readonly, copy) NSData *HTTPBody;
/* The cookies which a server sets are sent along the redirects of the same task; they are not kept for other tasks */
@property (readonly) BOOL HTTPShouldHandleCookies;

/* APEKITTEN STUB: these are stored and have no effect */
@property (nullable, readonly, copy) NSURL *mainDocumentURL;
@property (readonly) NSURLRequestNetworkServiceType networkServiceType;
@property (readonly) BOOL allowsCellularAccess;
@property (readonly) BOOL allowsExpensiveNetworkAccess;
@property (readonly) BOOL allowsConstrainedNetworkAccess;
@property (readonly) BOOL assumesHTTP3Capable;
@property (readonly) NSURLRequestAttribution attribution;
@property (readonly) BOOL HTTPShouldUsePipelining;

@end

@interface NSMutableURLRequest : NSURLRequest

@property (nullable, copy) NSURL *URL;
@property NSURLRequestCachePolicy cachePolicy;
@property NSTimeInterval timeoutInterval;
/* The usual methods are turned into upper case */
@property (copy) NSString *HTTPMethod;
/* As on macOS the setter adds to the fields which are there (and replaces those with the same name) */
@property (nullable, copy) NSDictionary<NSString *, NSString *> *allHTTPHeaderFields;
/* nil removes the field; a value with a line break is ignored */
- (void)setValue:(nullable NSString *)value forHTTPHeaderField:(NSString *)field;
/* "old,new" when the field has a value already */
- (void)addValue:(NSString *)value forHTTPHeaderField:(NSString *)field;
@property (nullable, copy) NSData *HTTPBody;
@property BOOL HTTPShouldHandleCookies;

/* APEKITTEN STUB: these are stored and have no effect */
@property (nullable, copy) NSURL *mainDocumentURL;
@property NSURLRequestNetworkServiceType networkServiceType;
@property BOOL allowsCellularAccess;
@property BOOL allowsExpensiveNetworkAccess;
@property BOOL allowsConstrainedNetworkAccess;
@property BOOL assumesHTTP3Capable;
@property NSURLRequestAttribution attribution;
@property BOOL HTTPShouldUsePipelining;

@end

NS_ASSUME_NONNULL_END

#endif /* APEKITTEN_FOUNDATION_NSURLREQUEST_H */
