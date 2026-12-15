#ifndef CRIOLLO_FOUNDATION_NSURLSESSION_H
#define CRIOLLO_FOUNDATION_NSURLSESSION_H

#import <Foundation/NSObject.h>
#import <Foundation/NSData.h>
#import <Foundation/NSError.h>
#import <Foundation/NSURL.h>

@class NSURLRequest;

@interface NSURLResponse : NSObject
@property (readonly, strong) NSURL *URL;
@property (readonly, copy) NSString *MIMEType;
@end

@interface NSURLSessionDataTask : NSObject
- (void)resume;
- (void)cancel;
@end

@interface NSURLSession : NSObject

+ (NSURLSession *)sharedSession;

- (NSURLSessionDataTask *)dataTaskWithURL:(NSURL *)url
                        completionHandler:(void (^)(NSData *data, NSURLResponse *response, NSError *error))completionHandler;
- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request
                            completionHandler:(void (^)(NSData *data, NSURLResponse *response, NSError *error))completionHandler;

@end

#endif /* CRIOLLO_FOUNDATION_NSURLSESSION_H */
