/*
 * Copyright (C) 2026 Oleksiy Yakovenko
 * Licensed under the MIT license, see the LICENSE file in the root of this repository.
 */

#ifndef APEKITTEN_MEDIAPLAYER_MEDIAPLAYER_H
#define APEKITTEN_MEDIAPLAYER_MEDIAPLAYER_H

#import <Foundation/Foundation.h>
#import <AppKit/NSImage.h>

typedef NS_ENUM(NSInteger, MPRemoteCommandHandlerStatus) {
    MPRemoteCommandHandlerStatusSuccess = 0,
    MPRemoteCommandHandlerStatusNoSuchContent = 100,
    MPRemoteCommandHandlerStatusNoActionableNowPlayingItem = 110,
    MPRemoteCommandHandlerStatusCommandFailed = 200
};

typedef NS_ENUM(NSUInteger, MPNowPlayingPlaybackState) {
    MPNowPlayingPlaybackStateUnknown = 0,
    MPNowPlayingPlaybackStatePlaying = 1,
    MPNowPlayingPlaybackStatePaused = 2,
    MPNowPlayingPlaybackStateStopped = 3
};

typedef NS_ENUM(NSUInteger, MPNowPlayingInfoMediaType) {
    MPNowPlayingInfoMediaTypeNone = 0,
    MPNowPlayingInfoMediaTypeAudio = 1,
    MPNowPlayingInfoMediaTypeVideo = 2
};

extern NSString *const MPMediaItemPropertyTitle;
extern NSString *const MPMediaItemPropertyArtist;
extern NSString *const MPMediaItemPropertyAlbumTitle;
extern NSString *const MPMediaItemPropertyArtwork;
extern NSString *const MPMediaItemPropertyPlaybackDuration;
extern NSString *const MPNowPlayingInfoPropertyElapsedPlaybackTime;
extern NSString *const MPNowPlayingInfoPropertyPlaybackRate;
extern NSString *const MPNowPlayingInfoPropertyIsLiveStream;
extern NSString *const MPNowPlayingInfoPropertyMediaType;

@interface MPRemoteCommandEvent : NSObject
@property (readonly) NSTimeInterval timestamp;
@end

@interface MPChangePlaybackPositionCommandEvent : MPRemoteCommandEvent
@property (readonly) NSTimeInterval positionTime;
@end

@interface MPRemoteCommand : NSObject
@property (nonatomic, assign, getter=isEnabled) BOOL enabled;
- (id)addTargetWithHandler:(MPRemoteCommandHandlerStatus (^)(MPRemoteCommandEvent *event))handler;
- (void)addTarget:(id)target action:(SEL)action;
- (void)removeTarget:(id)target;
- (void)removeTarget:(id)target action:(SEL)action;
@end

@interface MPRemoteCommandCenter : NSObject
@property (readonly) MPRemoteCommand *playCommand;
@property (readonly) MPRemoteCommand *pauseCommand;
@property (readonly) MPRemoteCommand *togglePlayPauseCommand;
@property (readonly) MPRemoteCommand *stopCommand;
@property (readonly) MPRemoteCommand *nextTrackCommand;
@property (readonly) MPRemoteCommand *previousTrackCommand;
@property (readonly) MPRemoteCommand *changePlaybackPositionCommand;
+ (MPRemoteCommandCenter *)sharedCommandCenter;
@end

@interface MPMediaItemArtwork : NSObject
@property (readonly) CGSize boundsSize;
- (instancetype)initWithBoundsSize:(CGSize)boundsSize requestHandler:(NSImage *(^)(CGSize size))requestHandler;
@end

@interface MPNowPlayingInfoCenter : NSObject
@property (nonatomic, copy) NSDictionary<NSString *, id> *nowPlayingInfo;
@property (nonatomic, assign) MPNowPlayingPlaybackState playbackState;
+ (MPNowPlayingInfoCenter *)defaultCenter;
@end

#endif /* APEKITTEN_MEDIAPLAYER_MEDIAPLAYER_H */
